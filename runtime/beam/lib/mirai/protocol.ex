defmodule Mirai.Protocol do
  @moduledoc """
  Contrat d'interface entre l'orchestration BEAM et les services natifs.

  Enveloppe binaire, champs en big-endian :

      magic | major | minor | type | flags | length | body
        4 o     1 o     1 o    2 o    2 o      4 o     N octets

  Le transport de référence est une socket `unix(4)` en `SOCK_SEQPACKET` : la
  frontière de datagramme porte la frontière de message, ce qui interdit toute
  recomposition « au mieux ».

  Règles (voir ARCHITECTURE §4 et ADR-0007) :

    * aucune enveloppe invalide n'est interprétée : `magic`, `major`, drapeaux
      réservés et longueur sont vérifiés, sinon le message est refusé ;
    * un `major` inconnu est refusé, jamais deviné ;
    * `type` est un entier brut : la validation sémantique du type appartient au
      service destinataire, pas au codec.

  L'encodage et le décodage sont inverses : `decode(encode(msg)) == {:ok, msg}`
  pour tout message valide.
  """

  alias Mirai.Protocol.Message

  import Bitwise

  @magic "MIRI"
  @major 1
  @minor 0
  @header_size 14
  @max_body 1_048_576
  # Drapeaux définis : aucun pour l'instant. Tout bit hors de ce masque est
  # réservé et doit être nul — un message qui en porte un est rejeté.
  @known_flags 0x0000

  @type encode_error ::
          :body_too_large | :bad_major | :bad_type | :bad_flags | :reserved_flags

  @type decode_error ::
          :truncated
          | {:bad_magic, binary()}
          | {:unsupported_major, non_neg_integer()}
          | {:reserved_flags, non_neg_integer()}
          | {:bad_length, non_neg_integer(), non_neg_integer()}

  @spec magic() :: binary()
  def magic, do: @magic

  @spec supported_major() :: non_neg_integer()
  def supported_major, do: @major

  @spec supported_minor() :: non_neg_integer()
  def supported_minor, do: @minor

  @spec header_size() :: pos_integer()
  def header_size, do: @header_size

  @spec max_body() :: pos_integer()
  def max_body, do: @max_body

  @spec encode(Message.t()) :: {:ok, binary()} | {:error, encode_error()}
  def encode(%Message{} = msg) do
    with :ok <- check_encodable(msg) do
      body = msg.body

      header =
        <<@magic::binary, msg.major, msg.minor, msg.type::16, msg.flags::16, byte_size(body)::32>>

      {:ok, header <> body}
    end
  end

  @spec decode(binary()) :: {:ok, Message.t()} | {:error, decode_error()}
  def decode(bin) when is_binary(bin) do
    cond do
      byte_size(bin) < @header_size ->
        {:error, :truncated}

      binary_part(bin, 0, byte_size(@magic)) != @magic ->
        {:error, {:bad_magic, binary_part(bin, 0, byte_size(@magic))}}

      true ->
        decode_header(bin)
    end
  end

  defp decode_header(<<@magic::binary, major, minor, type::16, flags::16, len::32, body::binary>>) do
    with :ok <- check_major(major),
         :ok <- check_reserved(flags),
         :ok <- check_length(len, byte_size(body)) do
      {:ok, %Message{major: major, minor: minor, type: type, flags: flags, body: body}}
    end
  end

  defp check_encodable(%Message{} = msg) do
    cond do
      byte_size(msg.body) > @max_body -> {:error, :body_too_large}
      msg.major not in 0..255 or msg.minor not in 0..255 -> {:error, :bad_major}
      msg.type not in 0..0xFFFF -> {:error, :bad_type}
      msg.flags not in 0..0xFFFF -> {:error, :bad_flags}
      reserved(msg.flags) != 0 -> {:error, :reserved_flags}
      true -> :ok
    end
  end

  defp check_major(@major), do: :ok
  defp check_major(other), do: {:error, {:unsupported_major, other}}

  defp check_reserved(flags) do
    case reserved(flags) do
      0 -> :ok
      _ -> {:error, {:reserved_flags, flags}}
    end
  end

  defp check_length(len, len), do: :ok
  defp check_length(len, actual), do: {:error, {:bad_length, len, actual}}

  defp reserved(flags), do: band(flags, bnot(@known_flags))
end

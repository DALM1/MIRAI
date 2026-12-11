defmodule Mirai.Native.Client do
  @moduledoc """
  Client d'un service natif privilégié, au-dessus d'un `Mirai.Native.Transport`.

  Le contenu est encodé par `Mirai.Protocol`. La BEAM ne détient aucun privilège
  noyau : elle demande, le service natif exécute. Le socket porte les droits du
  service (utilisateur système dédié), jamais ceux du monde.

  Le transport par défaut est `Mirai.Native.Transport.Unix` ; il est injectable
  pour les tests de panne.
  """

  alias Mirai.Native.Transport
  alias Mirai.Protocol
  alias Mirai.Protocol.Message

  @default_transport Transport.Unix

  @type t :: %__MODULE__{transport: module(), handle: Transport.handle()}

  defstruct [:transport, :handle]

  @spec default_transport() :: module()
  def default_transport, do: @default_transport

  @doc "Se connecte à la socket d'un service natif."
  @spec connect(Path.t(), keyword()) :: {:ok, t()} | {:error, term()}
  def connect(path, opts \\ []) when is_binary(path) do
    transport = Keyword.get(opts, :transport, @default_transport)

    with {:ok, handle} <- transport.open(path) do
      {:ok, %__MODULE__{transport: transport, handle: handle}}
    end
  end

  @doc "Encode puis envoie un message (un datagramme = un message)."
  @spec send_message(t(), Message.t()) :: :ok | {:error, term()}
  def send_message(%__MODULE__{transport: transport, handle: handle}, %Message{} = message) do
    with {:ok, bin} <- Protocol.encode(message) do
      transport.write(handle, bin)
    end
  end

  @doc "Reçoit et décode un message, rejette toute enveloppe invalide."
  @spec recv_message(t(), timeout()) :: {:ok, Message.t()} | {:error, term()}
  def recv_message(%__MODULE__{transport: transport, handle: handle}, timeout \\ 5_000) do
    case transport.read(handle, timeout) do
      {:ok, data} -> Protocol.decode(data)
      {:error, reason} -> {:error, reason}
    end
  end

  @spec close(t()) :: :ok
  def close(%__MODULE__{transport: transport, handle: handle}), do: transport.close(handle)
end

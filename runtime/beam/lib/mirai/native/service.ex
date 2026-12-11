defmodule Mirai.Native.Service do
  @moduledoc """
  Registre des services natifs et de leur identité (ADR-0008).

  Chaque service est décrit par le chemin de sa socket, l'utilisateur et le
  groupe propriétaires, ainsi que le mode attendu. L'orchestration — non
  privilégiée — ne se connecte qu'à une socket **conforme** : présente, de type
  socket, et jamais plus permissive que déclaré, en particulier sans aucun droit
  pour le monde (ARCHITECTURE §2 : « le socket a les droits du service, pas du
  monde »).

  La vérification a lieu côté orchestration pour qu'une socket mal déployée — ou
  remplacée après coup — ne soit jamais utilisée pour faire passer une requête.
  """

  import Bitwise

  @type name :: atom()

  @type identity :: %{
          socket: Path.t(),
          user: String.t(),
          group: String.t(),
          mode: non_neg_integer()
        }

  @socket_dir "/var/run/mirai"

  # Groupe partagé : l'orchestration (utilisateur `mirai`) et les sockets des
  # services. Le monde n'y a aucun droit.
  @service_group "mirai"
  @service_mode 0o660

  @services %{
    integrity: %{socket: @socket_dir <> "/integrity.sock", user: "root"},
    audit: %{socket: @socket_dir <> "/audit.sock", user: "root"},
    network: %{socket: @socket_dir <> "/network.sock", user: "root"},
    storage: %{socket: @socket_dir <> "/storage.sock", user: "root"},
    recovery: %{socket: @socket_dir <> "/recovery.sock", user: "root"}
  }

  @doc "Répertoire des sockets de services natifs."
  @spec socket_dir() :: Path.t()
  def socket_dir, do: @socket_dir

  @doc "Groupe partagé propriétaire des sockets."
  @spec service_group() :: String.t()
  def service_group, do: @service_group

  @doc "Noms des services déclarés."
  @spec list() :: [name()]
  def list, do: Map.keys(@services)

  @doc "Identité déclarée d'un service. Lève si le service est inconnu."
  @spec get(name()) :: identity()
  def get(name) do
    case Map.fetch(@services, name) do
      {:ok, %{socket: socket, user: user}} ->
        %{socket: socket, user: user, group: @service_group, mode: @service_mode}

      :error ->
        raise ArgumentError, "service natif inconnu : #{inspect(name)}"
    end
  end

  @doc "Chemin de la socket déclarée d'un service."
  @spec socket_path(name()) :: Path.t()
  def socket_path(name), do: get(name).socket

  @doc """
  Vérifie qu'une socket respecte l'identité déclarée, avant toute connexion.

  Rejette : socket absente, chemin qui n'est pas une socket, droits pour le monde,
  ou permissions plus larges que le mode déclaré. Ne lève jamais — la défaillance
  est une valeur, à charge de l'appelant de la traiter comme une indisponibilité.
  """
  @spec verify_socket(Path.t(), identity()) :: :ok | {:error, term()}
  def verify_socket(path, %{mode: mode}) do
    with {:ok, stat} <- stat(path),
         :ok <- check_type(path, stat),
         :ok <- check_permissions(path, stat, mode) do
      :ok
    end
  end

  def verify_socket(_path, other) do
    raise ArgumentError, "identité de service invalide : #{inspect(other)}"
  end

  defp stat(path) do
    case File.stat(path) do
      {:ok, stat} -> {:ok, stat}
      {:error, reason} -> {:error, {:socket_missing, path, reason}}
    end
  end

  defp check_type(_path, %File.Stat{type: :other}), do: :ok
  defp check_type(path, %File.Stat{type: type}), do: {:error, {:not_a_socket, path, type}}

  defp check_permissions(path, %File.Stat{mode: raw}, declared) do
    actual = raw &&& 0o777

    cond do
      (actual &&& 0o007) != 0 -> {:error, {:world_accessible, path, actual}}
      (actual &&& bnot(declared)) != 0 -> {:error, {:too_permissive, path, actual, declared}}
      true -> :ok
    end
  end
end

defmodule Mirai.Runtime do
  @moduledoc """
  Identité d'exécution de l'orchestration.

  La BEAM ne tourne **jamais en root** (ARCHITECTURE §2, ADR-0008). Ce module
  constate l'identité effective du processus et refuse un démarrage privilégié :
  un orchestrateur root pourrait ouvrir n'importe quelle socket et exécuter
  n'importe quelle action, ce qui annulerait la frontière de privilège que les
  services natifs sont censés matérialiser.

  L'orchestration s'exécute comme un utilisateur de service non privilégié,
  membre du groupe partagé `mirai` (voir `Mirai.Native.Service`).
  """

  @type uid :: non_neg_integer()

  @doc """
  UID effectif du processus, ou `:unknown` s'il est indéterminable.
  """
  @spec uid() :: uid() | :unknown
  def uid do
    case System.cmd("id", ["-u"], stderr_to_stdout: true) do
      {out, 0} ->
        case Integer.parse(String.trim(out)) do
          {uid, ""} when uid >= 0 -> uid
          _ -> :unknown
        end

      _ ->
        :unknown
    end
  end

  @doc """
  Vérifie que l'orchestration n'est pas privilégiée.

  Renvoie `:ok` pour un uid non nul, une erreur explicite pour root ou un uid
  indéterminable. L'uid peut être injecté pour rendre la décision testable.
  """
  @spec verify_privilege(uid() | :unknown) :: :ok | {:error, term()}
  def verify_privilege(uid \\ uid())

  def verify_privilege(0), do: {:error, {:running_as_root, 0}}
  def verify_privilege(uid) when is_integer(uid) and uid > 0, do: :ok
  def verify_privilege(:unknown), do: {:error, :unknown_user_id}
end

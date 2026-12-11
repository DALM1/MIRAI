defmodule Mirai.Application do
  @moduledoc """
  Point d'entrée OTP de l'orchestrateur MIRAI.

  L'application démarre un unique `system_supervisor` (voir
  `Mirai.Supervisor.System`) : toute la hiérarchie de supervision en découle.
  La BEAM n'exécute ici aucune action privilégiée ; les actions nécessitant des
  privilèges passent par un service natif via `Mirai.Native.Client`.

  Garde-fou d'identité : l'orchestration refuse de démarrer en root
  (`Mirai.Runtime`). Un orchestrateur privilégié annulerait la frontière de
  privilège vis-à-vis des services natifs.
  """

  use Application

  @impl true
  def start(_type, _args) do
    case Mirai.Runtime.verify_privilege() do
      :ok -> Mirai.Supervisor.System.start_link()
      {:error, reason} -> {:error, {:privileged_orchestrator, reason}}
    end
  end
end

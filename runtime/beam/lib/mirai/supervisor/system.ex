defmodule Mirai.Supervisor.System do
  @moduledoc """
  Superviseur racine (`system_supervisor`), entrée unique de l'orchestration.

  Enfants : les quatre superviseurs de groupe. Stratégie `one_for_one` : la
  défaillance d'un groupe n'entraîne pas celle des autres. L'intensité bornée
  (`Mirai.Supervisor.restart_intensity/0`) empêche toute boucle de redémarrage
  infinie.
  """

  use Supervisor

  alias Mirai.Supervisor.{Local, Network, Security, Storage}

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: :system_supervisor)
  end

  @impl true
  def init(_opts) do
    {max_restarts, max_seconds} = Mirai.Supervisor.restart_intensity()

    children = [Security, Network, Storage, Local]

    Supervisor.init(children,
      strategy: :one_for_one,
      max_restarts: max_restarts,
      max_seconds: max_seconds
    )
  end
end

defmodule Mirai.Supervisor.Local do
  @moduledoc """
  Groupe « système local » (`system_supervisor_local`) : matériel, processus,
  services.
  """

  use Mirai.Supervisor,
    name: :system_supervisor_local,
    children: [:hardware_monitor, :process_monitor, :service_manager]
end

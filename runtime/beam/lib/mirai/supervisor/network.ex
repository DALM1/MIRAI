defmodule Mirai.Supervisor.Network do
  @moduledoc """
  Groupe « réseau » (`network_supervisor`) : surveillance réseau, connexions.
  """

  use Mirai.Supervisor,
    name: :network_supervisor,
    children: [:network_monitor, :connection_manager]
end

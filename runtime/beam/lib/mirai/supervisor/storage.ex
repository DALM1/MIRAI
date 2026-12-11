defmodule Mirai.Supervisor.Storage do
  @moduledoc """
  Groupe « stockage » (`storage_supervisor`) : snapshots, récupération.

  Les mécanismes concernés sont privilégiés : ces monitors ne font que les
  piloter via un service natif, jamais directement.
  """

  use Mirai.Supervisor,
    name: :storage_supervisor,
    children: [:snapshot_manager, :recovery_manager]
end

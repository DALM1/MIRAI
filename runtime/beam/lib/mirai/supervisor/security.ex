defmodule Mirai.Supervisor.Security do
  @moduledoc """
  Groupe « sécurité » (`security_supervisor`) : intégrité, audit, politique.
  """

  use Mirai.Supervisor,
    name: :security_supervisor,
    children: [:integrity_monitor, :audit_service, :policy_service]
end

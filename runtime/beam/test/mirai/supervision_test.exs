defmodule Mirai.SupervisionTest.Intensity do
  @moduledoc """
  Superviseur de test à intensité nulle : le premier crash doit faire abandonner
  le superviseur, ce qui vérifie l'invariant « pas de boucle de redémarrage ».
  """

  use Supervisor

  def start_link(_opts), do: Supervisor.start_link(__MODULE__, [], name: __MODULE__)

  @impl true
  def init(_opts) do
    Supervisor.init([{Mirai.Monitor, name: :__forced_crash__}],
      strategy: :one_for_one,
      max_restarts: 0,
      max_seconds: 5
    )
  end
end

defmodule Mirai.SupervisionTest do
  use ExUnit.Case

  @groups %{
    security_supervisor: [:integrity_monitor, :audit_service, :policy_service],
    network_supervisor: [:network_monitor, :connection_manager],
    storage_supervisor: [:snapshot_manager, :recovery_manager],
    system_supervisor_local: [:hardware_monitor, :process_monitor, :service_manager]
  }

  test "l'arbre de supervision correspond à la spécification" do
    root =
      :system_supervisor
      |> Supervisor.which_children()
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()

    expected =
      Enum.sort([
        Mirai.Supervisor.Security,
        Mirai.Supervisor.Network,
        Mirai.Supervisor.Storage,
        Mirai.Supervisor.Local
      ])

    assert root == expected

    for {group, children} <- @groups do
      ids =
        group
        |> Supervisor.which_children()
        |> Enum.map(&elem(&1, 0))
        |> Enum.sort()

      assert ids == Enum.sort(children), "groupe #{group} inattendu"

      for child <- children do
        assert Process.whereis(child), "monitor #{child} absent"
      end
    end
  end

  test "l'intensité de redémarrage est bornée" do
    assert {max_restarts, max_seconds} = Mirai.Supervisor.restart_intensity()
    assert max_restarts > 0
    assert max_seconds > 0
  end

  test "un monitor redémarre après un crash" do
    before = Process.whereis(:integrity_monitor)
    assert is_pid(before)

    Process.exit(before, :kill)

    assert eventually(fn ->
             case Process.whereis(:integrity_monitor) do
               pid when is_pid(pid) -> pid != before
               _ -> false
             end
           end)
  end

  test "au-delà du seuil, le superviseur abandonne (pas de boucle infinie)" do
    sup = start_supervised!(Mirai.SupervisionTest.Intensity)
    ref = Process.monitor(sup)

    Process.exit(Process.whereis(:__forced_crash__), :kill)

    assert_receive {:DOWN, ^ref, :process, ^sup, :shutdown}, 1_000
  end

  defp eventually(fun, tries \\ 50) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(20) && eventually(fun, tries - 1)
    end
  end
end

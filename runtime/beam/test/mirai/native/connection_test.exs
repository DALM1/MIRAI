defmodule Mirai.Native.ConnectionTest do
  use ExUnit.Case

  alias Mirai.Native.Connection
  alias Mirai.Native.Transport.Stub
  alias Mirai.Protocol.Message

  setup do
    on_exit(fn -> Application.delete_env(:mirai, :transport_stub) end)
    :ok
  end

  defp stub(map), do: Application.put_env(:mirai, :transport_stub, map)

  defp start_connection(opts) do
    start_supervised!({Connection, Keyword.merge([transport: Stub, backoff: 10], opts)})
  end

  @tag capture_log: true
  test "arrêt : arrêt explicite après le seuil, pas de boucle infinie" do
    stub(%{open: fn -> {:error, :enoent} end})
    pid = start_connection(path: "/run/mirai/absent.sock", max_attempts: 2)

    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, :service_unavailable}, 1_000
  end

  test "délai : la requête échoue en timeout, le processus survit" do
    stub(%{open: fn -> {:ok, :handle} end, read: fn -> {:error, :timeout} end})
    pid = start_connection(path: "/run/mirai/slow.sock")

    assert {:error, :timeout} = Connection.request(pid, %Message{type: 1}, 50)
    assert Process.alive?(pid)
  end

  test "réponse invalide : rejetée sans crash" do
    stub(%{open: fn -> {:ok, :handle} end, read: fn -> {:ok, <<"XXXX", 0::size(80)>>} end})
    pid = start_connection(path: "/run/mirai/garbage.sock")

    assert {:error, {:bad_magic, "XXXX"}} = Connection.request(pid, %Message{type: 1}, 50)
    assert Process.alive?(pid)
  end

  test "perte de dépendance : détectée et signalée" do
    stub(%{open: fn -> {:ok, :handle} end, write: fn _data -> {:error, :closed} end})
    pid = start_connection(path: "/run/mirai/broken.sock")

    assert {:error, :closed} = Connection.request(pid, %Message{type: 1}, 50)
    assert Process.alive?(pid)
  end

  test "récupération contrôlée : reconnexion après une indisponibilité transitoire" do
    counter = :counters.new(1, [])

    stub(%{
      open: fn ->
        if :counters.get(counter, 1) == 0 do
          :counters.add(counter, 1, 1)
          {:error, :enoent}
        else
          {:ok, :handle}
        end
      end
    })

    pid = start_connection(path: "/run/mirai/late.sock", max_attempts: 5)

    assert eventually(fn -> Connection.status(pid) == :up end)
  end

  @tag capture_log: true
  test "service nommé sans socket conforme : indisponible, puis abandon" do
    stub(%{open: fn -> {:ok, :handle} end})
    path = Path.join(System.tmp_dir!(), "mirai_absent_#{System.unique_integer([:positive])}.sock")

    pid =
      start_supervised!(
        {Connection,
         service: :integrity, path: path, transport: Stub, backoff: 10, max_attempts: 2}
      )

    ref = Process.monitor(pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, :service_unavailable}, 1_000
  end

  test "service nommé avec socket conforme : la connexion s'établit" do
    path = make_socket(0o600)
    stub(%{open: fn -> {:ok, :handle} end})

    pid =
      start_supervised!(
        {Connection, service: :integrity, path: path, transport: Stub, backoff: 10}
      )

    assert eventually(fn -> Connection.status(pid) == :up end)
  end

  test "un service inconnu est refusé au démarrage" do
    Process.flag(:trap_exit, true)

    assert {:error, {%ArgumentError{}, _stack}} = Connection.start_link(service: :inconnu)
  end

  defp make_socket(mode) do
    path = Path.join(System.tmp_dir!(), "mirai_conn_#{System.unique_integer([:positive])}.sock")
    File.rm(path)
    {:ok, socket} = :socket.open(:local, :stream, :default)
    :ok = :socket.bind(socket, %{family: :local, path: path})
    File.chmod!(path, mode)
    on_exit(fn -> File.rm(path) end)
    path
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end
end

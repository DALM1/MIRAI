defmodule Mirai.Native.ServiceTest do
  use ExUnit.Case

  import Bitwise

  alias Mirai.Native.Service

  test "le registre déclare les services natifs attendus" do
    assert Enum.sort(Service.list()) == [:audit, :integrity, :network, :recovery, :storage]
    assert Service.socket_path(:integrity) == Path.join(Service.socket_dir(), "integrity.sock")
  end

  test "un service inconnu lève une erreur explicite" do
    assert_raise ArgumentError, fn -> Service.get(:inconnu) end
    assert_raise ArgumentError, fn -> Service.socket_path(:inconnu) end
  end

  test "l'identité déclarée n'accorde rien au monde" do
    identity = Service.get(:integrity)
    assert identity.group == Service.service_group()
    assert (identity.mode &&& 0o007) == 0
  end

  test "une socket absente est rejetée" do
    path = tmp_path()

    assert {:error, {:socket_missing, ^path, :enoent}} =
             Service.verify_socket(path, Service.get(:integrity))
  end

  test "un chemin qui n'est pas une socket est rejeté" do
    path = tmp_path(".file")
    File.write!(path, "pas une socket")
    on_exit(fn -> File.rm(path) end)

    assert {:error, {:not_a_socket, ^path, :regular}} =
             Service.verify_socket(path, Service.get(:integrity))
  end

  test "une socket conforme (0600, sous le mode déclaré) est acceptée" do
    path = make_socket(0o600)

    assert :ok = Service.verify_socket(path, Service.get(:integrity))
  end

  test "une socket accessible au monde est rejetée" do
    path = make_socket(0o666)

    assert {:error, {:world_accessible, ^path, 0o666}} =
             Service.verify_socket(path, Service.get(:integrity))
  end

  test "une socket plus permissive que déclaré est rejetée" do
    path = make_socket(0o770)

    assert {:error, {:too_permissive, ^path, 0o770, 0o660}} =
             Service.verify_socket(path, Service.get(:integrity))
  end

  defp tmp_path(ext \\ ".sock") do
    Path.join(System.tmp_dir!(), "mirai_test_#{System.unique_integer([:positive])}#{ext}")
  end

  # Crée une vraie socket Unix locale, fermée automatiquement à la fin du test
  # (le port appartient au processus de test).
  defp make_socket(mode) do
    path = tmp_path()
    File.rm(path)
    {:ok, socket} = :socket.open(:local, :stream, :default)
    :ok = :socket.bind(socket, %{family: :local, path: path})
    File.chmod!(path, mode)
    on_exit(fn -> File.rm(path) end)
    path
  end
end

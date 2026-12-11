defmodule Mirai.Native.ClientTest do
  use ExUnit.Case

  alias Mirai.Native.Client
  alias Mirai.Protocol
  alias Mirai.Protocol.Message

  setup do
    path =
      Path.join(
        System.tmp_dir!(),
        "mirai-test-#{System.unique_integer([:positive, :monotonic])}.sock"
      )

    {:ok, listener} = :socket.open(:local, :seqpacket, :default)
    :ok = :socket.bind(listener, %{family: :local, path: path})
    :ok = :socket.listen(listener)

    on_exit(fn ->
      :socket.close(listener)
      File.rm(path)
    end)

    %{listener: listener, path: path}
  end

  @tag :seqpacket
  test "aller-retour d'un message sur une socket unix seqpacket", %{
    listener: listener,
    path: path
  } do
    {:ok, client} = Client.connect(path)
    {:ok, peer} = :socket.accept(listener)

    msg = %Message{type: 0x0001, body: "ping"}
    assert :ok = Client.send_message(client, msg)

    assert {:ok, bin} = :socket.recv(peer, 0, 1_000)
    assert {:ok, ^msg} = Protocol.decode(bin)

    reply = %Message{type: 0x007F, body: "pong"}
    assert :ok = :socket.send(peer, Protocol.encode(reply) |> elem(1))

    assert {:ok, ^reply} = Client.recv_message(client, 1_000)

    assert :ok = Client.close(client)
    :socket.close(peer)
  end
end

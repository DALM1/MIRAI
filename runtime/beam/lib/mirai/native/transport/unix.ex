defmodule Mirai.Native.Transport.Unix do
  @moduledoc """
  Transport de référence : socket `unix(4)` en `SOCK_SEQPACKET`.

  Le type de socket préserve les frontières de message (un datagramme = un
  message). Disponible sur FreeBSD (cible), absent de Darwin (hôte de dev).
  """

  @behaviour Mirai.Native.Transport

  @impl true
  def open(path) when is_binary(path) do
    with {:ok, socket} <- :socket.open(:local, :seqpacket, :default) do
      case :socket.connect(socket, %{family: :local, path: path}) do
        :ok ->
          {:ok, socket}

        {:error, reason} ->
          :socket.close(socket)
          {:error, reason}
      end
    end
  end

  @impl true
  def write(socket, data), do: :socket.send(socket, data)

  @impl true
  def read(socket, timeout), do: :socket.recv(socket, 0, timeout)

  @impl true
  def close(socket), do: :socket.close(socket)
end

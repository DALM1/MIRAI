defmodule Mirai.Native.Transport.Stub do
  @moduledoc """
  Transport de test, piloté par l'environnement d'application
  `:mirai, :transport_stub`.

  Chaque clé (`:open`, `:write`, `:read`, `:close`) est une fonction sans
  argument pour `:open`/`:close`, à un argument pour `:write`/`:read`. Les clés
  absentes retombent sur un comportement sûr (`:enoent` à l'ouverture).
  """

  @behaviour Mirai.Native.Transport

  @impl true
  def open(_path), do: invoke(:open, fn -> {:error, :enoent} end, [])

  @impl true
  def write(_handle, data), do: invoke(:write, fn _data -> :ok end, [data])

  @impl true
  def read(_handle, _timeout), do: invoke(:read, fn -> {:error, :timeout} end, [])

  @impl true
  def close(_handle), do: invoke(:close, fn -> :ok end, [])

  defp invoke(key, default, args) do
    fun = Map.get(Application.get_env(:mirai, :transport_stub, %{}), key, default)

    case args do
      [] -> fun.()
      [arg] -> fun.(arg)
    end
  end
end

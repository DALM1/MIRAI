defmodule Mirai.Monitor do
  @moduledoc """
  Service supervisé minimal.

  Un « monitor » matérialise un point de surveillance nommé de l'arbre
  d'orchestration (ARCHITECTURE §4). Il ne détient aucun privilège noyau : toute
  action privilégiée passe par un service natif via `Mirai.Native.Client`.

  Il est conçu pour pouvoir être relocalisé sur un nœud BEAM dédié (frontière de
  défaillance) sans changement de contrat de supervision.
  """

  @behaviour GenServer

  @type t :: %{name: atom(), status: atom()}

  def child_spec(opts) do
    name = Keyword.fetch!(opts, :name)

    %{
      id: name,
      start: {__MODULE__, :start_link, [opts]},
      restart: :permanent,
      shutdown: 5_000,
      type: :worker
    }
  end

  def start_link(opts) do
    name = Keyword.fetch!(opts, :name)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "État courant du monitor identifié par `server`."
  @spec status(GenServer.server()) :: t()
  def status(server), do: GenServer.call(server, :status)

  @impl true
  def init(opts) do
    {:ok, %{name: Keyword.fetch!(opts, :name), status: :idle}}
  end

  @impl true
  def handle_call(:status, _from, state), do: {:reply, state, state}
end

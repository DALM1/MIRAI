defmodule Mirai.Native.Connection do
  @moduledoc """
  Gestionnaire de connexion à un service natif, avec reprise contrôlée.

  Détecte les défaillances — service absent, délai, réponse invalide, perte de
  dépendance — et applique une reprise à backoff borné. Au-delà du seuil, le
  processus s'arrête avec une raison explicite (`:service_unavailable`) : c'est
  le superviseur parent (intensité bornée, cf. `Mirai.Supervisor`) qui décide de
  la suite, jamais une boucle locale infinie.

  Une défaillance en cours de session (envoi ou réception) bascule la connexion
  en `:down` et déclenche une nouvelle tentative.

  La connexion est désignée soit par `:path` (chemin explicite), soit par
  `:service` (nom déclaré dans `Mirai.Native.Service`). Dans le second cas,
  l'identité de la socket est vérifiée avant toute connexion : une socket
  manquante ou non conforme est traitée comme une indisponibilité, jamais utilisée.
  """

  use GenServer

  alias Mirai.Native.Client
  alias Mirai.Native.Service
  alias Mirai.Protocol.Message

  @default_backoff 200
  @default_max_backoff 2_000
  @default_max_attempts 3
  @default_timeout 5_000

  @type status :: :up | :down

  def start_link(opts) do
    case Keyword.get(opts, :name) do
      nil -> GenServer.start_link(__MODULE__, opts)
      name -> GenServer.start_link(__MODULE__, opts, name: name)
    end
  end

  @doc "État de la connexion."
  @spec status(GenServer.server()) :: status()
  def status(server), do: GenServer.call(server, :status)

  @doc """
  Envoie une requête et attend la réponse.

  Toute défaillance est renvoyée telle quelle (`{:error, reason}`) et déclenche
  une reprise ; le processus ne plante jamais sur une réponse invalide.
  """
  @spec request(GenServer.server(), Message.t(), timeout()) ::
          {:ok, Message.t()} | {:error, term()}
  def request(server, %Message{} = message, timeout \\ @default_timeout) do
    GenServer.call(server, {:request, message, timeout}, timeout + 1_000)
  end

  @impl true
  def init(opts) do
    backoff = Keyword.get(opts, :backoff, @default_backoff)

    state = %{
      service: Keyword.get(opts, :service),
      path: resolve_path(opts),
      transport: Keyword.get(opts, :transport, Client.default_transport()),
      client: nil,
      status: :down,
      attempts: 0,
      backoff: backoff,
      initial_backoff: backoff,
      max_backoff: Keyword.get(opts, :max_backoff, @default_max_backoff),
      max_attempts: Keyword.get(opts, :max_attempts, @default_max_attempts)
    }

    {:ok, state, {:continue, :connect}}
  end

  @impl true
  def handle_continue(:connect, state), do: connect_step(state)

  @impl true
  def handle_info(:connect, state), do: connect_step(state)

  @impl true
  def handle_call(:status, _from, state), do: {:reply, state.status, state}

  @impl true
  def handle_call({:request, _message, _timeout}, _from, %{status: :down} = state) do
    {:reply, {:error, :service_unavailable}, state}
  end

  def handle_call({:request, message, timeout}, _from, state) do
    case exchange(state.client, message, timeout) do
      {:ok, reply} -> {:reply, {:ok, reply}, state}
      {:error, reason} -> {:reply, {:error, reason}, recover(state)}
    end
  end

  defp exchange(client, message, timeout) do
    with :ok <- Client.send_message(client, message) do
      Client.recv_message(client, timeout)
    end
  end

  defp connect_step(%{service: nil} = state), do: do_connect(state)

  defp connect_step(%{service: name} = state) do
    case Service.verify_socket(state.path, Service.get(name)) do
      :ok -> do_connect(state)
      {:error, _reason} -> retry(state)
    end
  end

  defp do_connect(state) do
    case Client.connect(state.path, transport: state.transport) do
      {:ok, client} ->
        fresh = %{
          state
          | client: client,
            status: :up,
            attempts: 0,
            backoff: state.initial_backoff
        }

        {:noreply, fresh}

      {:error, _reason} ->
        retry(state)
    end
  end

  defp resolve_path(opts) do
    cond do
      path = Keyword.get(opts, :path) -> path
      name = Keyword.get(opts, :service) -> Service.socket_path(name)
      true -> raise ArgumentError, "Mirai.Native.Connection requiert :path ou :service"
    end
  end

  defp retry(%{attempts: attempts} = state) when attempts + 1 >= state.max_attempts do
    # Seuil atteint : la reprise devient une décision du superviseur parent.
    {:stop, :service_unavailable, %{state | attempts: attempts + 1, status: :down}}
  end

  defp retry(state) do
    Process.send_after(self(), :connect, state.backoff)

    next = %{
      state
      | status: :down,
        attempts: state.attempts + 1,
        backoff: min(state.backoff * 2, state.max_backoff)
    }

    {:noreply, next}
  end

  defp recover(state) do
    if state.client, do: Client.close(state.client)
    Process.send_after(self(), :connect, state.initial_backoff)
    %{state | client: nil, status: :down, attempts: 1, backoff: state.initial_backoff}
  end
end

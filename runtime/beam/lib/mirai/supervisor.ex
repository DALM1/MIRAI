defmodule Mirai.Supervisor do
  @moduledoc """
  Fabrique et politique communes des superviseurs d'orchestration.

  Un **groupe** est une frontière de défaillance (ARCHITECTURE §4) : ses
  enfants sont isolés avec une stratégie `one_for_one` et une intensité de
  redémarrage bornée. Au-delà du seuil, le superviseur de groupe abandonne ; la
  remontée est prise en charge par le superviseur parent, ce qui interdit toute
  boucle de redémarrage infinie.

  Chaque groupe est généré par `use Mirai.Supervisor, name: ..., children: [...]`.
  """

  @max_restarts 3
  @max_seconds 5

  @doc "Intensité de redémarrage partagée : `{max_restarts, max_seconds}`."
  @spec restart_intensity() :: {pos_integer(), pos_integer()}
  def restart_intensity, do: {@max_restarts, @max_seconds}

  defmacro __using__(opts) do
    name = Keyword.fetch!(opts, :name)
    children = Keyword.fetch!(opts, :children)
    max_restarts = Keyword.get(opts, :max_restarts, @max_restarts)
    max_seconds = Keyword.get(opts, :max_seconds, @max_seconds)

    quote do
      use Supervisor

      @impl true
      def init(_opts) do
        children = for child <- unquote(children), do: {Mirai.Monitor, name: child}

        Supervisor.init(children,
          strategy: :one_for_one,
          max_restarts: unquote(max_restarts),
          max_seconds: unquote(max_seconds)
        )
      end

      def start_link(opts \\ []) do
        Supervisor.start_link(__MODULE__, opts, name: unquote(name))
      end
    end
  end
end

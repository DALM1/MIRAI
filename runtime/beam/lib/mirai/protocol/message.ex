defmodule Mirai.Protocol.Message do
  @moduledoc """
  Enveloppe d'un message du contrat `Mirai.Protocol`.

  `major` par défaut = version majeure supportée par `Mirai.Protocol` (1).
  """

  @type t :: %__MODULE__{
          major: non_neg_integer(),
          minor: non_neg_integer(),
          type: non_neg_integer(),
          flags: non_neg_integer(),
          body: binary()
        }

  defstruct major: 1, minor: 0, type: 0, flags: 0, body: <<>>
end

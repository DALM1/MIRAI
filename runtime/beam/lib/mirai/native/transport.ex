defmodule Mirai.Native.Transport do
  @moduledoc """
  Abstraction de transport vers un service natif.

  Deux implémentations : `Mirai.Native.Transport.Unix` (socket `unix(4)` en
  `SOCK_SEQPACKET`, la cible) et `Mirai.Native.Transport.Stub` (tests). La
  frontière permet de tester les défaillances — service absent, délai, réponse
  invalide, perte de dépendance — là où le type de socket n'existe pas, sans
  dépendre de l'hôte.
  """

  @type handle :: term()

  @callback open(Path.t()) :: {:ok, handle()} | {:error, term()}
  @callback write(handle(), binary()) :: :ok | {:error, term()}
  @callback read(handle(), timeout()) :: {:ok, binary()} | {:error, term()}
  @callback close(handle()) :: :ok
end

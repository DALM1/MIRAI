ExUnit.start()

# AF_UNIX SOCK_SEQPACKET est supporté par FreeBSD (cible) mais pas par Darwin
# (hôte de développement). Les tests qui en dépendent sont exclus là où le type
# de socket est absent, plutôt que d'échouer pour une raison d'hôte.
seqpacket? =
  case :socket.open(:local, :seqpacket, :default) do
    {:ok, socket} ->
      :socket.close(socket)
      true

    _ ->
      false
  end

unless seqpacket? do
  ExUnit.configure(exclude: [seqpacket: true])
end

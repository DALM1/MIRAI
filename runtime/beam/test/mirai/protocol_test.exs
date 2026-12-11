defmodule Mirai.ProtocolTest do
  use ExUnit.Case, async: true

  alias Mirai.Protocol
  alias Mirai.Protocol.Message

  describe "encode/decode" do
    test "aller-retour d'un message avec corps" do
      msg = %Message{type: 0x0001, body: "ping"}

      assert {:ok, bin} = Protocol.encode(msg)
      assert byte_size(bin) == Protocol.header_size() + byte_size("ping")
      assert {:ok, ^msg} = Protocol.decode(bin)
    end

    test "aller-retour d'un message sans corps" do
      msg = %Message{type: 0x0002}

      assert {:ok, bin} = Protocol.encode(msg)
      assert {:ok, ^msg} = Protocol.decode(bin)
    end

    test "en-tête porte magic et version supportée" do
      assert Protocol.magic() == "MIRI"
      assert Protocol.supported_major() == 1
      assert Protocol.supported_minor() == 0
      assert Protocol.header_size() == 14
    end
  end

  describe "rejets" do
    test "enveloppe tronquée" do
      assert {:error, :truncated} = Protocol.decode(<<"MIRI", 0, 0>>)
    end

    test "magic invalide" do
      assert {:error, {:bad_magic, "XXXX"}} = Protocol.decode(<<"XXXX", 0::size(80)>>)
    end

    test "version majeure inconnue refusée" do
      bin = <<"MIRI", 2, 0, 1::16, 0::16, 0::32>>
      assert {:error, {:unsupported_major, 2}} = Protocol.decode(bin)
    end

    test "drapeaux réservés rejetés" do
      bin = <<"MIRI", 1, 0, 1::16, 1::16, 0::32>>
      assert {:error, {:reserved_flags, 1}} = Protocol.decode(bin)
    end

    test "longueur incohérente avec le corps" do
      bin = <<"MIRI", 1, 0, 1::16, 0::16, 5::32, "ab">>
      assert {:error, {:bad_length, 5, 2}} = Protocol.decode(bin)
    end

    test "corps trop volumineux refusé à l'encodage" do
      body = :binary.copy(<<0>>, Protocol.max_body() + 1)
      assert {:error, :body_too_large} = Protocol.encode(%Message{body: body})
    end
  end
end

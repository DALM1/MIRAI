defmodule Mirai.RuntimeTest do
  use ExUnit.Case

  alias Mirai.Runtime

  test "un uid non privilégié est accepté" do
    assert Runtime.verify_privilege(1000) == :ok
    assert Runtime.verify_privilege(1) == :ok
  end

  test "root est refusé avec une raison explicite" do
    assert Runtime.verify_privilege(0) == {:error, {:running_as_root, 0}}
  end

  test "un uid indéterminable est refusé" do
    assert Runtime.verify_privilege(:unknown) == {:error, :unknown_user_id}
  end

  test "l'identité effective est lisible sur l'hôte" do
    assert is_integer(Runtime.uid())
  end
end

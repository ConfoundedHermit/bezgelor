defmodule BezgelorData.AmpPowerFallbackTest do
  # This test temporarily removes one row from the shared store.
  use ExUnit.Case, async: false

  alias BezgelorData.{Abilities, Store}

  @moduletag :no_client_data
  @formula_table :bezgelor_data_game_formulas
  @amp_formula_id 942

  test "the missing formula uses the build 16042 AMP power budget" do
    original = :ets.take(@formula_table, @amp_formula_id)
    on_exit(fn -> :ets.insert(@formula_table, original) end)

    assert Store.get_game_formula(@amp_formula_id) == :error
    assert Abilities.amp_power(9, 3) == 0
    assert Abilities.amp_power(10) == 7
    assert Abilities.amp_power(16) == 13
    assert Abilities.amp_power(50) == 47
    assert Abilities.amp_power(16, 3) == 16
  end
end

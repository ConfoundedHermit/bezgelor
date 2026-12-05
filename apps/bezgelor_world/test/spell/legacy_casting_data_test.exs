defmodule BezgelorWorld.Spell.LegacyCastingDataTest do
  use ExUnit.Case, async: false

  alias BezgelorWorld.Spell.Caster

  test "base Plasma Wall still casts at low energy when its casting data predates the waiver" do
    table = :bezgelor_data_spell4_casting
    spell = 38_787
    original = :ets.take(table, spell)

    on_exit(fn ->
      :ets.delete(table, spell)
      :ets.insert(table, original)
    end)

    request = %{spell4_id: spell}

    unit = %{
      guid: 0x2000_0001,
      position: {1.0, 2.0, 3.0},
      rotation: {1.5, 0.0, 0.0},
      type: :player,
      class: 1,
      auras: [42_908],
      vitals: %{6 => 249}
    }

    # The old exporter omitted Plasma Wall entirely. It could export other
    # spells' flags and costs, but never their caster prerequisite.
    for legacy <- [nil, %{propertyFlags: 0x100404}] do
      if legacy, do: :ets.insert(table, {spell, legacy})
      {_caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
      assert [{:to_all, :server_spell_start, _} | _] = actions
    end
  end
end

defmodule BezgelorWorld.Spell.PropertyModifiersTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Spell.PropertyModifiers

  defp bits(f), do: :binary.decode_unsigned(<<f::float-32>>)

  defp aura(fields), do: %{modifier: PropertyModifiers.from_effect(fields)}

  test "flat, percentage and per-level modifiers, highest priority first" do
    # Property 35 (AssaultRating)
    flat = aura(%{dataBits00: 35, dataBits01: 1, dataBits03: bits(50.0)})
    pct = aura(%{dataBits00: 35, dataBits01: 2, dataBits02: bits(1.5)})
    level = aura(%{dataBits00: 35, dataBits01: 0, dataBits04: bits(2.0)})

    # Priority 2 (x1.5) first, then +50, then +2 per level (level 3).
    assert %{35 => 206.0} = PropertyModifiers.apply(%{35 => 100.0}, [flat, pct, level], 3)
  end

  test "auras without modifiers and absent properties (defaults) are handled" do
    assert PropertyModifiers.apply(%{1 => 5.0}, [%{cc_state: 8}], 1) == %{1 => 5.0}

    m = aura(%{dataBits00: 7, dataBits03: bits(10.0)})
    assert %{7 => 110.0} = PropertyModifiers.apply(%{}, [m], 1, fn 7 -> 100.0 end)
  end

  test "tank Strikethrough adds unrounded Support Power at the row's priority" do
    effect = %{
      id: 220_114,
      dataBits00: 32,
      dataBits01: 3,
      parameterType00: 13,
      parameterValue00: 0.8
    }

    caster = %{properties: %{36 => 251.0}}
    tank = %{modifier: PropertyModifiers.from_effect(effect, caster)}
    strikethrough = aura(%{dataBits00: 32, dataBits01: 1, dataBits02: bits(2.0)})
    properties = %{32 => 10.0}

    # 251 rating gives 62.75 power and +50.2 rating, then the lower-priority multiplier applies.
    result = PropertyModifiers.apply(properties, [strikethrough, tank], 15)
    assert_in_delta result[32], 120.4, 0.0001

    other = %{modifier: PropertyModifiers.from_effect(%{effect | id: 1}, caster)}
    assert PropertyModifiers.apply(properties, [other], 15)[32] == 10.0
  end
end

defmodule BezgelorWorld.Spell.PropertyModifiersTest do
  use ExUnit.Case, async: false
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

  describe "stacks (#1314)" do
    # the Explorer Trailblazing buff 46279: run speed x1.3 per stack, up to five stacks
    defp stacked(spell4_id, stacks),
      do:
        aura(%{dataBits00: 100, dataBits02: bits(1.3)})
        |> Map.merge(%{spell4_id: spell4_id, stacks: stacks})

    test "the Trailblazing buff adds its percentage once per stack" do
      assert %{100 => v1} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(46_279, 1)], 1)
      assert %{100 => v3} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(46_279, 3)], 1)
      assert_in_delta v1, 1.3, 1.0e-5
      assert_in_delta v3, 1.9, 1.0e-5
    end

    test "other spells keep one application of their modifier unless the switch says all" do
      assert %{100 => v} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(1_234, 3)], 1)
      assert_in_delta v, 1.3, 1.0e-5

      Application.put_env(:bezgelor_world, :stack_property_modifiers, :all)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :stack_property_modifiers) end)

      assert %{100 => v} = PropertyModifiers.apply(%{100 => 1.0}, [stacked(1_234, 3)], 1)
      assert_in_delta v, 1.9, 1.0e-5
    end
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

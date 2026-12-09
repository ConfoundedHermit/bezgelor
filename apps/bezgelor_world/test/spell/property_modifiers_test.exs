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

  test "rating conversion adds the modified source without subtracting it" do
    row = %{id: 157_947, effectType: 145, dataBits00: 47, dataBits01: 60, dataBits02: bits(0.5)}
    conversion = %{modifier: PropertyModifiers.conversion_from_effect(row)}
    source_buff = aura(%{dataBits00: 47, dataBits03: bits(50.0)})
    base = %{47 => 100.0, 60 => 20.0}

    assert PropertyModifiers.apply(base, [conversion, source_buff], 50) == %{
             47 => 150.0,
             60 => 95.0
           }

    assert PropertyModifiers.apply(base, [source_buff, conversion], 50) == %{
             47 => 150.0,
             60 => 95.0
           }

    assert PropertyModifiers.apply(base, [source_buff], 50) == %{47 => 150.0, 60 => 20.0}
    assert PropertyModifiers.conversion_from_effect(%{row | id: 228_153}) == nil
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

defmodule BezgelorWorld.Spell.ClassStackPropertyModifiersTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.PropertyModifiers

  # Build 16042 per-stack tooltip amounts, not values derived from the tested rows.
  @flat [
    {91_462, 102, 0.01},
    {138_554, 143, 0.01},
    {138_560, 143, 0.02},
    {138_561, 143, 0.03},
    {145_187, 12, 2.0},
    {147_783, 122, 0.025},
    {148_057, 141, 0.02},
    {148_058, 142, 0.02},
    {148_059, 143, 0.02},
    {149_167, 102, 0.03},
    {178_585, 142, 0.025},
    {209_925, 141, 0.05},
    {209_926, 142, 0.05},
    {209_927, 143, 0.05},
    {229_864, 141, 0.03},
    {229_865, 142, 0.03},
    {229_866, 143, 0.03},
    {229_930, 101, 0.075}
  ]
  @multiplier [
    {137_162, 42, 0.025},
    {137_224, 35, 0.015},
    {137_226, 36, 0.015},
    {221_395, 36, 0.15}
  ]

  for {mode, rows} <- [flat: @flat, multiplier: @multiplier],
      {effect_id, property, amount} <- rows do
    test "effect #{effect_id} applies its #{mode} amount per stack" do
      effect_id = unquote(effect_id)
      property = unquote(property)
      amount = unquote(amount)
      multiplier? = unquote(mode == :multiplier)
      base = if multiplier?, do: 100.0, else: 1.0
      change = if multiplier?, do: base * amount, else: amount

      for stacks <- [1, 2, 1] do
        aura = modifier(effect_id, stacks)
        result = PropertyModifiers.apply(%{property => base}, [aura], 50)
        assert_in_delta result[property], base + stacks * change, 0.0001
      end
    end
  end

  test "a count by itself does not opt an unverified modifier into per-stack scaling" do
    # Indomitable's tooltip gives the armor amount but not its stack formula.
    assert PropertyModifiers.apply(%{42 => 100.0}, [modifier(148_140, 3)], 50) ==
             PropertyModifiers.apply(%{42 => 100.0}, [modifier(148_140, 1)], 50)
  end

  defp modifier(effect_id, stacks) do
    {:ok, row} = Store.get(:spell4_effects, effect_id)
    %{effect_id: effect_id, stacks: stacks, modifier: PropertyModifiers.from_effect(row)}
  end
end

defmodule BezgelorWorld.Spell.CreatureDamageMultiplierTest do
  @moduledoc """
  `config :bezgelor_world, creature_damage_multiplier: x` scales a creature's hit on a player
  or on a player's pet, and nothing else (`DamageCalculator.creature_scaled/3`).
  """
  # Changes application config, which every test sees.
  use ExUnit.Case, async: false

  alias BezgelorWorld.Spell.DamageCalculator

  # A Damage row (type 8) of physical damage (type 0), its multiplier 1.0 (dataBits00 = 1.0f) and
  # a per-level part only (parameter type 10, as Kick's): 3 x 33.4 = about 100 at level 3.
  @hit %{
    id: 1,
    spellId: 1,
    targetFlags: 4,
    effectType: 8,
    damageType: 0,
    dataBits00: 1_065_353_216,
    parameterType00: 0,
    parameterType01: 0,
    parameterType02: 10,
    parameterValue00: 0.0,
    parameterValue01: 0.0,
    parameterValue02: 33.4
  }

  @player %{
    type: :player,
    entity_type: 20,
    level: 3,
    health: 300,
    max_health: 300,
    shield: 0,
    properties: %{}
  }
  @creature %{
    type: :creature,
    entity_type: 0,
    level: 3,
    health: 300,
    max_health: 300,
    shield: 0,
    properties: %{}
  }
  @pet Map.put(@creature, :owner_guid, 0x2000_0001)

  setup do
    previous = Application.fetch_env(:bezgelor_world, :creature_damage_multiplier)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :creature_damage_multiplier, value)
        :error -> Application.delete_env(:bezgelor_world, :creature_damage_multiplier)
      end
    end)
  end

  defp multiplier(x), do: Application.put_env(:bezgelor_world, :creature_damage_multiplier, x)

  @tag :no_client_data
  test "the test environment leaves creature damage as the data says" do
    assert DamageCalculator.creature_damage_multiplier() == 1.0
  end

  @tag :no_client_data
  test "an unset, negative or non-numeric multiplier counts as 1.0" do
    Application.delete_env(:bezgelor_world, :creature_damage_multiplier)
    assert DamageCalculator.creature_damage_multiplier() == 1.0

    for bad <- [-1, "2", nil] do
      multiplier(bad)
      assert DamageCalculator.creature_damage_multiplier() == 1.0
    end

    multiplier(2)
    assert DamageCalculator.creature_damage_multiplier() == 2.0
  end

  @tag :no_client_data
  test "1.0 changes nothing" do
    multiplier(1.0)
    assert DamageCalculator.creature_scaled(100, @creature, @player) == 100
  end

  @tag :no_client_data
  test "a creature's hit on a player is scaled" do
    multiplier(2.0)
    assert DamageCalculator.creature_scaled(100, @creature, @player) == 200

    multiplier(0.5)
    assert DamageCalculator.creature_scaled(100, @creature, @player) == 50
  end

  @tag :no_client_data
  test "a creature's hit on a player's pet is scaled" do
    multiplier(2.0)
    assert DamageCalculator.creature_scaled(100, @creature, @pet) == 200
  end

  @tag :no_client_data
  test "a player's hit, a pet's hit and a creature's hit on a creature are not" do
    multiplier(2.0)
    assert DamageCalculator.creature_scaled(100, @player, @creature) == 100
    assert DamageCalculator.creature_scaled(100, @pet, @creature) == 100
    assert DamageCalculator.creature_scaled(100, @pet, @player) == 100
    assert DamageCalculator.creature_scaled(100, @creature, @creature) == 100
  end

  test "calculate/4 scales the base, so the whole hit follows" do
    random = fn
      95, 103 -> 100
      1, 10_000 -> 9_999
    end

    multiplier(1.0)
    {:hit, plain} = DamageCalculator.calculate(@creature, @player, @hit, random: random)

    assert plain.raw_damage > 90

    multiplier(2.0)
    {:hit, doubled} = DamageCalculator.calculate(@creature, @player, @hit, random: random)
    assert doubled.raw_damage == 2 * plain.raw_damage
    assert doubled.adjusted_damage == 2 * plain.adjusted_damage

    # A player hitting a creature is the same at either setting.
    {:hit, from_player} = DamageCalculator.calculate(@player, @creature, @hit, random: random)
    multiplier(1.0)

    assert {:hit, ^from_player} =
             DamageCalculator.calculate(@player, @creature, @hit, random: random)
  end
end

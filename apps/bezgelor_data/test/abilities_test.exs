defmodule BezgelorData.AbilitiesTest do
  use ExUnit.Case, async: true

  alias BezgelorData.{Abilities, Amps, Store}

  # Relentless Strikes: Spell4Base 18309 has nine tiers (Spell4 32078, 48040 ... 48050).
  @relentless 18309

  describe "tier points" do
    test "come from XpPerLevel.abilityPointsPerLevel: none before level 10, one a level after" do
      assert Abilities.tier_points(1) == 0
      assert Abilities.tier_points(9) == 0
      assert Abilities.tier_points(10) == 1
      assert Abilities.tier_points(15) == 6
      assert Abilities.tier_points(50) == 41
    end
  end

  describe "ability tiers" do
    test "a class ability has nine tiers; the fourth and eighth upgrades cost five points" do
      assert Abilities.max_tier(@relentless) == 9
      costs = for tier <- 1..9, do: Abilities.tier_cost(@relentless, tier)
      assert costs == [0, 1, 1, 1, 5, 1, 1, 1, 5]
    end

    test "holding an ability at a tier costs the tiers up to it" do
      assert Abilities.tier_total_cost(@relentless, 1) == 0
      assert Abilities.tier_total_cost(@relentless, 4) == 3
      assert Abilities.tier_total_cost(@relentless, 5) == 8
      assert Abilities.tier_total_cost(@relentless, 9) == 16
      assert Abilities.spent_tier_points(%{@relentless => 5, 1 => 1}) == 8
    end

    test "a single-tier spell has one tier and no cost" do
      assert Abilities.max_tier(1) == 1
      assert Abilities.tier_total_cost(1, 1) == 0
    end

    test "each tier index has its own Spell4" do
      assert Abilities.tier_spell4(@relentless, 1) == 32078
      assert Abilities.tier_spell4(@relentless, 2) == 48040
      assert Abilities.tier_spell4(@relentless, 9) == 48050
      assert Abilities.tier_spell4(@relentless, 10) == nil
    end

    test "tier levels come from Spell4TierRequirements (tier index 2 at level 10)" do
      assert Abilities.tier_level(1) == 0
      assert Abilities.tier_level(2) == 10
      assert Abilities.tier_level(3) == 15
      assert Abilities.tier_level(9) == 45
    end
  end

  describe "LAS slots" do
    test "open by level from ActionSlotPrereq: 1, 1, 1, 4, 5, 7, 9, 10" do
      unlocks = Abilities.slot_unlocks()
      assert for(slot <- 0..7, do: unlocks[slot]) == [1, 1, 1, 4, 5, 7, 9, 10]
      assert unlocks[10] == :never
      assert unlocks[11] == :never
    end

    test "slot_unlocked?/2" do
      assert Abilities.slot_unlocked?(0, 1)
      refute Abilities.slot_unlocked?(3, 3)
      assert Abilities.slot_unlocked?(3, 4)
      assert Abilities.slot_unlocked?(7, 10)
      refute Abilities.slot_unlocked?(7, 9)
      refute Abilities.slot_unlocked?(11, 50)
      assert Abilities.slot_unlocked?(9, 1)
    end
  end

  describe "AMP power" do
    test "the loaded formula gives 7 at level 10 and one more a level" do
      assert {:ok, _} = Store.get_game_formula(942)
      assert Abilities.amp_power(9) == 0
      assert Abilities.amp_power(10) == 7
      assert Abilities.amp_power(15) == 12
      assert Abilities.amp_power(16) == 13
      assert Abilities.amp_power(50) == 47
    end

    test "bonus power from the server adds" do
      assert Abilities.amp_power(15, 3) == 15
      assert Abilities.amp_power(5, 3) == 0
    end
  end

  describe "AMP respec price (the client's FUN_1403d16c0)" do
    test "the level factor" do
      assert Abilities.respec_factor(10) == 20
      assert Abilities.respec_factor(15) == 137
      assert Abilities.respec_factor(50) == 11_111
    end

    test "a full or category respec is the factor times the power in use" do
      assert Abilities.respec_price(:power, 15, 12) == 137 * 12
      assert Abilities.respec_price(:power, 15, 0) == 0
    end

    test "a single respec is 1.1 times the factor times the AMP and its dependents' power" do
      assert Abilities.respec_price(:single, 15, 3) == trunc(137 * 1.1 * 3)
    end
  end

  describe "AMP catalog" do
    test "a class sees its own 87 AMPs and the shared ones, less two stray rows with no category" do
      assert length(Amps.catalog(1)) == 87 + 376 - 2
      refute Enum.any?(Amps.catalog(1), &(&1.classId == 16))
      assert Enum.all?(Amps.catalog(1), &(&1.classId in [0, 1]))
    end
  end

  describe "AMP rules" do
    # Warrior (class 1): Critical Hit I/II/III are AMPs 23, 24, 25 (category 3, tier 0, one
    # power each, each requires the one before).
    @ctx %{class: 1, level: 15, bonus_power: 0, unlocked: []}

    test "a chain is valid in any order, once the earlier AMPs are in" do
      assert Amps.validate([23, 24, 25], @ctx) == :ok
      assert Amps.validate([25, 23, 24], @ctx) == :ok
    end

    test "an AMP needs the one it requires" do
      assert {:error, :invalid_series, 24} = Amps.validate([24], @ctx)
      assert {:error, :invalid_series, 25} = Amps.validate([23, 25], @ctx)
    end

    test "other classes' AMPs and unknown ids are refused" do
      assert {:error, :unknown_class, 172} = Amps.validate([172], @ctx)
      assert {:error, :invalid_id, 999_999} = Amps.validate([999_999], @ctx)
    end

    test "the test rows (class 16) are another class" do
      assert {:error, :unknown_class, 1} = Amps.validate([1], @ctx)
    end

    test "power is limited by level" do
      assert {:error, :not_enough_power, nil} = Amps.validate([23, 24, 25], %{@ctx | level: 9})
      # 12 power at level 15
      assert Amps.validate([23, 24, 25], @ctx) == :ok
    end

    test "inlaid AMPs need unlocking" do
      # AMP 20 (shared, category 3 tier 1) has unlock item 30462; its category tier needs 3 power first
      assert {:error, :locked_inlaid, 20} = Amps.validate([23, 24, 25, 20], @ctx)
      assert Amps.validate([23, 24, 25, 20], %{@ctx | unlocked: [20], level: 20}) == :ok
    end

    test "a category's second tier needs 3 power in its first, the third 11 in the first two" do
      # AMP 30 is Warrior category 3, tier 1 (cost 4); 23-25 (3 power) unlock it
      assert {:error, :locked_category_tier, 30} = Amps.validate([30], @ctx)
      assert {:error, :locked_category_tier, 30} = Amps.validate([23, 24, 30], @ctx)
      assert Amps.validate([23, 24, 25, 30], @ctx) == :ok
      assert Amps.highest_tier_unlocked([], 3) == 1
      assert Amps.highest_tier_unlocked([23, 24, 25], 3) == 2
    end

    test "power in a category" do
      assert Amps.category_power([23, 24, 25, 16], 3) == 3
      assert Amps.category_power([23, 24, 25, 16], 4) == 1
    end
  end

  describe "AMP respec" do
    @ctx %{class: 1, level: 20, bonus_power: 0, unlocked: []}

    test "dependents of an AMP are the ones that lead on from it" do
      assert Enum.sort(Amps.dependents([23, 24, 25, 27], 23)) == [24, 25]
      assert Amps.dependents([23, 24, 25], 25) == []
    end

    test "a single respec takes the AMP and its dependents" do
      assert {:ok, removed, remaining} = Amps.respec([23, 24, 25, 27], {:single, 24}, @ctx)
      assert Enum.sort(removed) == [24, 25]
      assert Enum.sort(remaining) == [23, 27]
    end

    test "a section respec takes a category, a full one everything" do
      assert {:ok, [16], [23, 24]} = Amps.respec([23, 24, 16], {:section, 4}, @ctx)
      assert {:ok, [23, 24, 16], []} = Amps.respec([23, 24, 16], :full, @ctx)
    end

    test "a respec that would leave an AMP's category tier locked is refused" do
      # 30 is tier 2 and needs 3 power in tier 1; removing 25 leaves 2
      assert {:error, :locked_category_tier} = Amps.respec([23, 24, 25, 30], {:single, 25}, @ctx)
      assert {:ok, _, _} = Amps.respec([23, 24, 25, 30], {:single, 30}, @ctx)
    end
  end
end

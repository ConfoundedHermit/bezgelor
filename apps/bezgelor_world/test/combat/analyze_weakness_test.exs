defmodule BezgelorWorld.Combat.AnalyzeWeaknessTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.{Caster, DamageCalculator, Unit}
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @pos {1000.0, 10.0, 1000.0}
  @stealth 46_073
  @analyze_base 23_183
  @damage %{id: 1, effectType: 8, damageType: 1, dataBits00: 1_065_353_216, dataBits01: 500}
  @spell %{id: 1}

  setup do
    {zone, world_id} = start_zone()
    owner = enter_player(zone, 1, class: 5, level: 50, position: @pos)
    target = spawn_creature(world_id, ahead(@pos, 0.0, 2.0), health: 10_000)
    plain = zone |> creature(target) |> Unit.from_creature()

    attacker = %{
      guid: owner,
      type: :player,
      entity_type: 20,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      alive?: true,
      properties: %{}
    }

    {:ok, zone: zone, attacker: attacker, target: target, plain: plain}
  end

  for {tier, child, duration} <- [{1, 60_738, 8_000}, {9, 60_748, 12_000}] do
    test "rank #{tier} boosts only the Stalker who marked the target, until expiry", ctx do
      %{attacker: owner, plain: plain} = ctx
      {marked, deadlines} = mark(ctx, unquote(tier), unquote(child), unquote(duration))
      other = %{owner | guid: owner.guid + 1}

      # The three rows must not stack on a single hit. Check each damage school.
      for school <- 1..3 do
        deadline = Map.fetch!(deadlines, school)
        effect = %{@damage | damageType: school}
        before = hit(owner, plain, effect, deadline - 1)

        assert before > 0
        assert hit(owner, marked, effect, deadline - 1) == round(before * 1.2)
        assert hit(other, marked, effect, deadline - 1) == before
        # The mark is still in the snapshot when the deadline is reached.
        assert hit(owner, marked, effect, deadline) == before
      end
    end
  end

  test "a tick or a missile uses the mark that is active when its damage lands", ctx do
    %{attacker: owner, plain: plain} = ctx
    {marked, deadlines} = mark(ctx, 1, 60_738, 8_000)
    deadline = Map.fetch!(deadlines, @damage.damageType)
    before = hit(owner, plain, @damage, deadline - 1)
    boosted = round(before * 1.2)

    dot = %{
      caster_guid: owner.guid,
      effect_unique_id: 1,
      periodic: %{effect: @damage, spell4: @spell, caster: owner}
    }

    assert dealt(Caster.periodic_tick(dot, marked, random: &fixed/2, now: deadline - 1)) ==
             boosted

    assert dealt(Caster.periodic_tick(dot, marked, random: &fixed/2, now: deadline)) == before

    assert {:hit, roll} =
             DamageCalculator.calculate(owner, marked, @damage,
               random: &fixed/2,
               now: deadline - 1,
               defer_hit: true,
               defer_shield: true
             )

    missile = %{
      roll: roll,
      caster: owner,
      effect: @damage,
      spell4: @spell,
      source: %{spell4_id: @spell.id, root_spell4_id: 0},
      pvp_factor: 1.0,
      announce_cast_id: nil
    }

    assert dealt(Caster.resolve_hit(marked, missile, now: deadline - 1)) == boosted
    assert dealt(Caster.resolve_hit(marked, missile, now: deadline)) == before
  end

  defp mark(%{zone: zone, attacker: %{guid: owner}, target: target}, tier, child, duration) do
    cast(zone, owner, {:spell4, @stealth})
    eventually(fn -> PlayerAuras.stealthed?(zone_state(zone).player_info[owner]) end)

    Instance.cast_spell(zone, owner, %{
      spell4_base_id: @analyze_base,
      tier: tier,
      target_id: target,
      client_cast_id: 2
    })

    # Wait for the existing death proc so this test reaches the damage checks
    # even on a build which does not apply the damage rows.
    {state, proc} =
      eventually(fn ->
        state = creature(zone, target)

        with %{} = proc <-
               Enum.find(
                 Map.values(Map.get(state, :auras, %{})),
                 &match?(%{spell4_id: ^child, caster_guid: ^owner, type: 14}, &1)
               ) do
          {state, proc}
        end
      end)

    assert proc.duration == duration
    marked = Unit.from_creature(state)

    # Each school row receives its own insertion timestamp.
    deadlines =
      for %{caster: ^owner, code: code, expires_at: deadline, at_impact: true} <-
            marked.personal_mods,
          into: %{},
          do: {code - 5, deadline}

    {marked, deadlines}
  end

  defp hit(attacker, victim, effect, now) do
    assert {:hit, %{adjusted_damage: amount}} =
             DamageCalculator.calculate(attacker, victim, effect, random: &fixed/2, now: now)

    amount
  end

  defp dealt(actions) do
    assert [amount] = for({:damage, _, amount, _} <- actions, do: amount)
    amount
  end

  defp fixed(95, 103), do: 100
  defp fixed(1, 10_000), do: 9_999
end

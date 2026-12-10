defmodule BezgelorWorld.Combat.IntimidateThreatTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @lead 100_000

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  for {name, class, ability} <- [{"Atomic Surge", 1, 18_578}, {"Razor Storm", 5, 23_892}] do
    test "#{name} matches the NPC threat leader before a follow-up hit", ctx do
      {leader, caster, npc} = combat(ctx, unquote(class))
      before = creature(ctx.zone, npc)

      cast(ctx.zone, caster, unquote(ability), npc)

      matched = forced_target(ctx.zone, npc, caster)
      assert matched.ai.threat_table[leader] == @lead

      # Any ordinary damage from the cast is separate from matching the threat.
      # Atomic Surge's damage can land after its CC row.
      cast_damage = before.entity.health - matched.entity.health
      caster_threat = matched.ai.threat_table[caster]
      assert caster_threat >= @lead
      assert caster_threat <= @lead + cast_damage

      assert {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, npc, caster, 1)
      assert creature(ctx.zone, npc).ai.threat_table[caster] >= caster_threat + 1

      eventually(
        fn ->
          c = creature(ctx.zone, npc)
          not controlled_by?(c, caster) and c.ai.target_guid == caster
        end,
        8_000,
        "the caster did not stay ahead after Intimidate expired"
      )

      assert_consistent(ctx.zone)
    end
  end

  test "Intimidate matches the living leader before the creature tick removes stale entries", ctx do
    {leader, caster, npc} = combat(ctx, 1)
    dead = enter_player(ctx.zone, 3, position: @pos, level: 15, health: 1_000_000, report: false)
    departed = enter_player(ctx.zone, 4, position: @pos, level: 15, health: 1_000_000, report: false)
    assert {:ok, _} = Instance.leave(ctx.zone, departed)
    {world, instance} = ctx.zone
    before = creature(ctx.zone, npc)

    state =
      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        # Seed the state that exists after a death or departure but before the next AI tick.
        state = put_in(state.entities[dead].health, 0)

        state =
          update_in(state.zone_creatures.creatures[npc].ai.threat_table, fn threat ->
            Map.merge(threat, %{dead => 2 * @lead, departed => 3 * @lead})
          end)

        {:noreply, state} =
          Instance.handle_cast(
            {:cast_spell, caster, %{spell4_base_id: 18_578, target_id: npc, client_cast_id: 1}},
            state
          )

        # Deliver Atomic Surge's zero-delay execution now, before cleanup can run.
        # The queued timer has no effect after the cast has executed.
        [{cast_id, _cast}] =
          Enum.filter(state.player_info[caster].caster.pending, fn {_id, cast} ->
            cast.spell4.id == 32_351
          end)

        {:noreply, state} = Instance.handle_info({:spell_execute, caster, cast_id}, state)
        state
      end)

    matched = state.zone_creatures.creatures[npc]
    assert controlled_by?(matched, caster)
    assert matched.ai.threat_table[dead] == 2 * @lead
    assert matched.ai.threat_table[departed] == 3 * @lead
    assert matched.ai.threat_table[leader] == @lead
    assert matched.ai.threat_table[caster] >= @lead
    assert matched.ai.threat_table[caster] <= @lead + before.entity.health - matched.entity.health
  end

  test "Plasma Blast forces the same target without matching threat", ctx do
    {leader, caster, npc} = combat(ctx, 1)

    cast(ctx.zone, caster, 18_569, npc)

    taunted = forced_target(ctx.zone, npc, caster)
    assert taunted.ai.threat_table[leader] == @lead
    assert taunted.ai.threat_table[caster] < @lead

    eventually(
      fn ->
        c = creature(ctx.zone, npc)
        not controlled_by?(c, caster) and c.ai.target_guid == leader
      end,
      7_000,
      "the original leader did not get aggro back after Taunt expired"
    )

    assert_consistent(ctx.zone)
  end

  defp combat(ctx, class) do
    leader =
      enter_player(ctx.zone, 1, position: @pos, level: 15, health: 1_000_000, report: false)

    npc_pos = ahead(@pos, 0.0, 4.0)

    caster =
      enter_player(ctx.zone, 2,
        class: class,
        position: ahead(npc_pos, 0.0, 4.0),
        yaw: :math.pi(),
        level: 15,
        health: 1_000_000,
        report: false
      )

    npc = spawn_creature(ctx.world_id, npc_pos, level: 15, health: 1_000_000)
    assert {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, npc, leader, @lead)
    assert {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, npc, caster, 10)
    assert creature(ctx.zone, npc).ai.target_guid == leader

    {leader, caster, npc}
  end

  defp forced_target(zone, npc, caster) do
    eventually(
      fn ->
        c = creature(zone, npc)
        if c.ai.target_guid == caster and controlled_by?(c, caster), do: c
      end,
      3_000,
      "the creature was not forced to target the caster"
    )
  end

  defp controlled_by?(creature, caster) do
    now = System.monotonic_time(:millisecond)

    creature
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.any?(fn aura ->
      aura[:cc_state] == 13 and aura.caster_guid == caster and not Auras.expired?(aura, now)
    end)
  end
end

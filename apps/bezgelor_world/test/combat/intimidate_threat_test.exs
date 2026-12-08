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

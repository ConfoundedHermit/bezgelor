defmodule BezgelorWorld.Spell.LastingCooldownModifierTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCooldownStart
  alias BezgelorWorld.Spell.{Auras, Caster, CooldownModifier, PlayerProperties, Prerequisite}
  alias BezgelorWorld.Zone.PlayerAuras

  @stealth_mastery 59_417
  @lethal_nano_skin 46_073
  @nano_skin_group 182
  @stealth_mastery_gate 37_077

  test "Stealth Mastery affects fresh Nano Skin cooldowns only while the AMP aura is held" do
    unit = player(5)
    {caster, unit, _actions} = run(Caster.new(), @stealth_mastery, unit, 0, false)

    # In combat, Stealth On's separate out-of-combat adjustment does not run.
    {active, _unit, actions} = run(caster, @lethal_nano_skin, unit, 1_000)
    assert active.cooldowns[@lethal_nano_skin] == 23_000
    assert active.shared_cooldowns[@nano_skin_group] == {@lethal_nano_skin, 23_000}
    refute Map.has_key?(active.shared_cooldowns, 248)
    # The client applies Stealth Mastery as it creates each timer. The
    # pre-Go duration must be the input to that calculation, not its result.
    personal = cooldown(@lethal_nano_skin, 25_000)
    shared = cooldown(@lethal_nano_skin, 25_000, @nano_skin_group)
    assert [^personal, ^shared, {:to_all, :server_spell_go, _}] = cooldown_wire(actions)

    assert @stealth_mastery in Auras.spell_ids(unit.aura_container)
    assert Prerequisite.met?(@stealth_mastery_gate, unit)

    # Tactical Retreat names group 248 but not 182, so its timers are unmodified.
    {unrelated, _unit, actions} = run(caster, 38_912, unit, 1_000)
    assert unrelated.cooldowns[38_912] == 31_000
    assert unrelated.shared_cooldowns[248] == {38_912, 1_350}
    assert cooldown(38_912, 350, 248) in actions

    {auras, _events} = Auras.remove(unit.aura_container, {:spell4, @stealth_mastery}, :removed)
    removed = with_auras(unit, auras)
    refute Prerequisite.met?(@stealth_mastery_gate, removed)

    {normal, _unit, actions} = run(caster, @lethal_nano_skin, removed, 1_000)
    assert normal.cooldowns[@lethal_nano_skin] == 26_000
    assert normal.shared_cooldowns[@nano_skin_group] == {@lethal_nano_skin, 26_000}
    assert normal.shared_cooldowns[248] == {@lethal_nano_skin, 1_350}
    assert cooldown(@lethal_nano_skin, 25_000) in actions
    assert cooldown(@lethal_nano_skin, 25_000, @nano_skin_group) in actions
    assert cooldown(@lethal_nano_skin, 350, 248) in actions
  end

  test "a shared timer started between cast admission and execution gets an absolute update" do
    {caster, unit, _} = run(Caster.new(), @stealth_mastery, player(5), 0, false)
    {caster, actions} = Caster.cast(caster, %{spell4_id: @lethal_nano_skin}, unit, 1_000, world())
    assert {:schedule, delay, id} = List.keyfind(actions, :schedule, 0)
    at = 1_000 + delay

    # Agile Nano Skin uses the same group. The client replaces by group even
    # though the new shared timer comes from a different source spell.
    caster = Caster.with_shared_cooldowns(caster, %{@nano_skin_group => {38_782, 5_000}}, at)
    {active, actions} = Caster.execute(caster, id, unit, at, world())

    assert active.cooldowns[@lethal_nano_skin] == at + 22_000
    assert active.shared_cooldowns[@nano_skin_group] == {@lethal_nano_skin, at + 22_000}
    personal = cooldown(@lethal_nano_skin, 25_000)
    shared = cooldown(@lethal_nano_skin, 22_000, @nano_skin_group)
    assert [^personal, ^shared, {:to_all, :server_spell_go, _}] = cooldown_wire(actions)
  end

  test "applying Stealth Mastery updates running timers with absolute durations after Go" do
    caster =
      Caster.new()
      |> Caster.with_cooldowns(%{@lethal_nano_skin => 25_000}, 0)
      |> Caster.with_shared_cooldowns(%{@nano_skin_group => {@lethal_nano_skin, 25_000}}, 0)

    {active, _unit, actions} = run(caster, @stealth_mastery, player(5), 1_000, false)

    assert active.cooldowns[@lethal_nano_skin] == 22_000
    assert active.shared_cooldowns[@nano_skin_group] == {@lethal_nano_skin, 22_000}
    personal = cooldown(@lethal_nano_skin, 21_000)
    shared = cooldown(@lethal_nano_skin, 21_000, @nano_skin_group)
    assert [{:to_all, :server_spell_go, _}, ^personal, ^shared] = cooldown_wire(actions)
  end

  test "restoring Stealth Mastery keeps short timers live through the client's Go" do
    caster =
      Caster.new()
      |> Caster.with_cooldowns(%{@lethal_nano_skin => 2_000}, 0)
      |> Caster.with_shared_cooldowns(%{@nano_skin_group => {@lethal_nano_skin, 2_000}}, 0)

    request = %{
      spell4_id: @stealth_mastery,
      user_initiated: false,
      restore_cooldown_auras: %{{@stealth_mastery, 142_298} => nil}
    }

    {caster, actions} = Caster.cast(caster, request, player(5), 1_000, world())
    assert {:schedule, delay, id} = List.keyfind(actions, :schedule, 0)
    {restored, actions} = Caster.execute(caster, id, player(5), 1_000 + delay, world())
    assert restored.cooldowns == caster.cooldowns
    assert restored.shared_cooldowns == caster.shared_cooldowns

    remaining = 1_000 - delay
    headroom_personal = cooldown(@lethal_nano_skin, remaining + 3_000)
    headroom_shared = cooldown(@lethal_nano_skin, remaining + 3_000, @nano_skin_group)
    personal = cooldown(@lethal_nano_skin, remaining)
    shared = cooldown(@lethal_nano_skin, remaining, @nano_skin_group)

    assert [^headroom_personal, ^headroom_shared, {:to_all, :server_spell_go, _}, ^personal, ^shared] =
             cooldown_wire(actions)
  end

  test "a finite percentage modifier stops at its expiry without changing the global cooldown" do
    # Client test spell 22840 uses 108 both as a shared group and as its GCD.
    # Cannon Volley's counter row 128577 reduces matching cooldowns to 60% for 2 s.
    {caster, unit, _} = run(Caster.new(), 54_344, player(1), 0, false)
    {active, _unit, actions} = run(caster, 22_840, unit, 1_999)
    assert active.cooldowns[22_840] == 2_359
    assert active.shared_cooldowns[108] == {22_840, 2_749}
    assert Caster.global_cooldown_until(active, 0) == 3_249
    assert cooldown(22_840, 600) in actions
    assert cooldown(22_840, 1_250, 108) in actions
    assert [%{expires_at: 2_000}] = Map.values(unit.aura_container)

    # The zone may not have swept the expired aura yet.
    {expired, _unit, actions} = run(caster, 22_840, unit, 2_000)
    assert expired.cooldowns[22_840] == 2_600
    assert expired.shared_cooldowns[108] == {22_840, 3_250}
    assert Caster.global_cooldown_until(expired, 0) == 3_250
    assert cooldown(22_840, 600) in actions
    assert cooldown(22_840, 1_250, 108) in actions
  end

  test "Power Strike's persistence gate controls its lasting modifier on new timers" do
    # The only shared matches for its group 107 in build 16042 are test/deprecated spells.
    counter = 54_337
    onslaught = 22_837
    group = 107
    low_energy = %{player(1) | vitals: %{6 => 250}}

    {_, blocked, _} = run(Caster.new(), counter, low_energy, 0, false)
    assert blocked.cooldown_modifier_auras == []

    ready = %{low_energy | vitals: %{6 => 251}}
    {caster, affected, _} = run(Caster.new(), counter, ready, 0, false)
    assert [%{effect_id: 128_560, persistence: [19_411]}] = affected.cooldown_modifier_auras

    {active, _, actions} = run(caster, onslaught, affected, 1_000)
    assert active.cooldowns[onslaught] == 1_300
    assert active.shared_cooldowns[group] == {onslaught, 1_199}
    assert Caster.global_cooldown_until(active, 0) == 2_500
    assert cooldown(onslaught, 500) in actions
    assert cooldown(onslaught, 333, group) in actions

    # Losing the gate removes the effect through the normal persistence check.
    {info, packets, _} =
      PlayerAuras.check_persistence(%{auras: affected.aura_container}, affected.guid, low_energy)

    assert info.auras == %{}
    assert [{:to_all, :server_spell_buff_remove, _}] = packets

    {normal, _, _} = run(caster, onslaught, with_auras(low_energy, info.auras), 1_000)
    assert normal.cooldowns[onslaught] == 1_500
    assert normal.shared_cooldowns[group] == {onslaught, 1_333}
    assert Caster.global_cooldown_until(normal, 0) == 2_500
  end

  test "the Stance Master spell modifies both fresh Juggernaut cooldowns" do
    {caster, unit, _} = run(Caster.new(), 59_187, player(1), 0, false)
    {active, _unit, actions} = run(caster, 47_022, unit, 1_000)

    assert active.cooldowns[47_022] == 55_000
    assert active.shared_cooldowns[135] == {47_022, 55_000}
    assert cooldown(47_022, 60_000) in actions
    assert cooldown(47_022, 60_000, 135) in actions
  end

  test "the Escapist rune matches Fade Out's spell group" do
    {caster, unit, _} = run(Caster.new(), 82_079, player(3), 0, false)
    {active, _unit, actions} = run(caster, 33_081, unit, 1_000)

    assert active.cooldowns[33_081] == 28_600
    assert cooldown(33_081, 30_000) in actions
  end

  test "overlapping modifiers run in application order, with mode 0 using the original time" do
    spell4 = 33_081

    auras =
      for {effect_id, at, mode, value} <- [
            {20, 2, 2, 1_000.0},
            {30, 1, 3, 3_000.0},
            {10, 2, 0, 0.5}
          ] do
        %{
          effect_unique_id: effect_id,
          applied_at: at,
          expires_at: nil,
          cooldown_mod: {:modify_cooldown, 1, spell4, mode, value}
        }
      end

    mods = CooldownModifier.active_for(%{cooldown_modifier_auras: auras}, spell4, 3)
    assert CooldownModifier.starting_time(10_000, mods) == 6_000
    assert CooldownModifier.starting_time(0, [{:modify_cooldown, 1, spell4, 3, 3_000.0}]) == 0
  end

  defp player(class) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      in_combat?: true,
      class: class,
      vitals: %{},
      abilities: [],
      action_set: []
    }
    |> with_auras(%{})
  end

  defp with_auras(unit, auras) do
    Map.merge(unit, %{
      aura_container: auras,
      cooldown_modifier_auras:
        Enum.filter(Map.values(auras), &is_map_key(&1, :cooldown_mod)),
      auras: Auras.spell_ids(auras),
      aura_stacks: Auras.stack_counts(auras)
    })
  end

  defp world do
    %{
      units_near: fn _, _ -> [] end,
      unit: fn _ -> nil end,
      random: fn _min, max -> max end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp run(caster, spell4, unit, now, user_initiated \\ true) do
    world = world()

    request = %{spell4_id: spell4, user_initiated: user_initiated}
    {caster, actions} = Caster.cast(caster, request, unit, now, world)
    assert {:schedule, delay, id} = List.keyfind(actions, :schedule, 0)
    at = now + delay
    {caster, actions} = Caster.execute(caster, id, unit, at, world)
    assert Enum.any?(actions, &match?({:spell_success, ^spell4, _}, &1))

    guid = unit.guid

    auras =
      Enum.reduce(actions, unit.aura_container, fn
        {:apply_aura, ^guid, aura}, auras -> elem(Auras.add(auras, aura, at), 0)
        _, auras -> auras
      end)

    {caster, with_auras(unit, auras), actions}
  end

  defp cooldown_wire(actions) do
    Enum.filter(actions, fn
      {_, opcode, _} when opcode in [:server_spell_go, :server_spell_cooldown_start] -> true
      _ -> false
    end)
  end

  defp cooldown(spell4, duration, group \\ nil) do
    packet = %ServerSpellCooldownStart{
      spell4_id: spell4,
      time_remaining_ms: duration,
      shared_cooldown_id: group
    }

    {:ok, writer} = ServerSpellCooldownStart.write(packet, PacketWriter.new())
    {:to_caster, :server_spell_cooldown_start, PacketWriter.to_binary(writer)}
  end
end

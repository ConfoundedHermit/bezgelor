defmodule BezgelorWorld.Combat.StealthStateTest do
  @moduledoc """
  Production reports 61, 62, 119, 128, 140, 150, 155, 235, 292, 295 (bez-1ti6, bez-gmo9): a
  Stalker in stealth is not stealthed for the game: Analyze Weakness (its Stealth prerequisite
  13653) says its prerequisite is missing, and the movement and pose do not change. The client
  sets a unit's stealth state from ServerUnitStealth (0x08F5), which nothing sent.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  # Stealth - Stalker - Base - Offensive - Activate (Spell4).
  @stealth 46073
  @player_id 10

  # [{unit, stealthed?}] of the ServerUnitStealth messages sent to the test's player so far.
  defp stealth_messages(acc \\ []) do
    receive do
      {:sent, @player_id, :server_unit_stealth, <<unit::little-32, _::7, flag::1>>} ->
        stealth_messages([{unit, flag == 1} | acc])

      {:sent, _, _, _} ->
        stealth_messages(acc)
    after
      300 -> Enum.reverse(acc)
    end
  end

  test "entering stealth tells the client, and so does leaving it" do
    packet_log()
    {zone, _world} = start_zone()
    player = enter_player(zone, @player_id, class: 5, level: 15, position: @pos, health: 1_000_000)

    cast(zone, player, {:spell4, @stealth})

    eventually(
      fn -> PlayerAuras.stealthed?(zone_state(zone).player_info[player]) end,
      3_000,
      "stealth never applied"
    )

    assert {player, true} in stealth_messages()

    # An attack breaks it.
    Instance.default_attack(zone, player)

    eventually(
      fn -> not PlayerAuras.stealthed?(zone_state(zone).player_info[player]) end,
      3_000,
      "stealth never ended"
    )

    assert {player, false} in stealth_messages()
  end

  test "equipped default attack leaves Lethal stealth after its opening attack only" do
    packet_log(false)
    old_passives = Application.get_env(:bezgelor_world, :innate_passives, false)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, old_passives) end)

    {zone, world} = start_zone()
    id = System.unique_integer([:positive])
    guid = EntityId.player(id)
    # Death's Light Claws in the primary weapon slot select the armed default (55198).
    character = %{
      id: id,
      class: 5,
      level: 15,
      faction_id: 166,
      equipped: [%{item_id: 16_404, slot: 16}]
    }

    player = %Entity{guid: guid, type: :player, name: "Stalker", level: 15, position: @pos}
    conn = connection(id)
    :ok = Instance.enter(zone, player, character, conn)

    assert %{default_attack: 55_198, spells: %{action_set: slots}} =
             zone_state(zone).player_info[guid]

    assert 23_148 in slots

    # Enter schedules the stance passive asynchronously. Wait for its actual listener before
    # triggering it and keep the hostile unit out of the fixture until stealth is established.
    assert eventually(
             fn -> player_has_effect?(zone, guid, 147_119) end,
             5_000,
             "Lethal passive did not land"
           )

    cast(zone, guid, {:spell4, @stealth})

    assert eventually(
             fn -> PlayerAuras.stealthed?(zone_state(zone).player_info[guid]) end,
             5_000,
             "Stalker did not enter stealth"
           )

    assert eventually(
             fn -> player_has_effect?(zone, guid, 146_910) end,
             5_000,
             "Lethal stealth proc did not land"
           )

    target = spawn_creature(world, ahead(@pos, 0.0, 2.0), level: 15, health: 100_000)

    :ok =
      Instance.update_creature(zone, target, fn creature ->
        # 100% Crit Avoidance prevents natural crits, even with the exit-stealth Empower.
        entity = %{creature.entity | properties: Map.put(creature.entity.properties, 105, 1.0)}
        creature |> Map.put(:entity, entity) |> Map.put(:auto_attack, false)
      end)

    view(target, conn)
    Instance.set_target(zone, guid, target)

    # Analyze Weakness is a normal player press with keep-stealth mode, not an attack.
    cast(zone, guid, {:spell4, 38_803}, target)

    assert eventually(fn ->
             Enum.any?(Map.get(creature(zone, target), :auras, %{}), fn {_, aura} ->
               aura.spell4_id == 60_738
             end)
           end)

    assert PlayerAuras.stealthed?(zone_state(zone).player_info[guid])
    flush_sent()

    Instance.default_attack(zone, guid)
    first = collect(2_500, id)
    assert started_spell?(first, 55_198)
    assert started_spell?(first, 38_765)
    assert default_damage_results(first, guid, target) == [{38_767, 1}, {38_767, 1}, {38_767, 1}]
    assert {:server_unit_stealth, <<guid::little-32, 0::8>>} in first
    refute PlayerAuras.stealthed?(zone_state(zone).player_info[guid])

    Instance.default_attack(zone, guid)
    second = collect(2_500, id)
    assert started_spell?(second, 55_198)
    # The repeat may advance the normal rapid-tap chain or restart it after its deadline.
    assert [{spell, 2}, {spell, 2}, {spell, 2}] = default_damage_results(second, guid, target)
    assert spell in [38_767, 39_467]
  end

  defp player_has_effect?(zone, guid, effect_id) do
    Enum.any?(Map.get(zone_state(zone).player_info[guid], :auras, %{}), fn {_, aura} ->
      aura.effect_id == effect_id
    end)
  end

  defp started_spell?(packets, spell4_id) do
    Enum.any?(packets, fn
      {:server_spell_start, data} -> SpellPacketDecode.start(data).spell4_id == spell4_id
      _ -> false
    end)
  end

  defp default_damage_results(packets, guid, target) do
    casts =
      for {:server_spell_start, data} <- packets,
          %{server_unique_id: id, caster_id: ^guid, spell4_id: spell} <- [
            SpellPacketDecode.start(data)
          ],
          spell in [38_767, 39_467],
          into: %{},
          do: {id, spell}

    immediate =
      for {:server_spell_go, data} <- packets,
          %{server_unique_id: id, targets: targets} = SpellPacketDecode.go(data),
          spell = casts[id],
          %{unit_id: ^target, effects: effects} <- targets,
          %{damage: %{combat_result: result}} <- effects,
          do: {spell, result}

    delayed =
      for {:server_spell_effect_result_announce, data} <- packets,
          %{server_unique_id: id, target_id: ^target, results: results} <- [
            SpellPacketDecode.effect_result_announce(data)
          ],
          spell = casts[id],
          %{combat_result: result} <- results,
          do: {spell, result}

    immediate ++ delayed
  end

  test "a player who arrives later is told of the stealthed one" do
    packet_log()
    {zone, _world} = start_zone()
    stalker = enter_player(zone, @player_id, class: 5, level: 15, position: @pos, health: 1_000_000)

    cast(zone, stalker, {:spell4, @stealth})

    eventually(
      fn -> PlayerAuras.stealthed?(zone_state(zone).player_info[stalker]) end,
      3_000,
      "stealth never applied"
    )

    _ = stealth_messages()

    # The newcomer's connection reports as player 11.
    enter_player(zone, 11, position: {1002.0, 10.0, 1000.0}, health: 1_000)

    assert eventually(
             fn ->
               receive do
                 {:sent, 11, :server_unit_stealth, <<unit::little-32, _::7, 1::1>>} -> unit == stalker
               after
                 200 -> false
               end
             end,
             3_000,
             "the newcomer was not told"
           )
  end
end

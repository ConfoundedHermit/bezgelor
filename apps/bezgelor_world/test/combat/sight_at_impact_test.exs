defmodule BezgelorWorld.Combat.SightAtImpactTest do
  @moduledoc """
  A targeted hit lands only if the terrain does not cover the line between the attacker and
  its target when it lands (bez-iere; owner rule 2026-10-22: "in range and not shielded by
  geometry, you're hit; out of range or fully shielded, you're not"). `BezgelorWorld.Sight`
  checks the line at each execution; a hit the client times (a swing that connects at its
  model's Hit, a missile in flight: `Spell.HitTiming`) is checked again as it lands
  (`Zone.Instance` `{:spell_impact, ...}`, `{:creature_spell_impact, ...}`), with the same eye
  height and margin.

  In a zone on a written heightmap (flat ground at -100 with a 6 m ridge along x = 100..104):

    * a yeti's swing (Spell4 33251, Hit 533 ms in) at a player who steps behind the ridge before
      the blow connects does not land; one who steps along open ground is hit;
    * a player's bolt (Spell4 23081: one Damage row at the primary target, timed by its missile)
      at a creature does not land when the player steps behind the ridge while it flies, and the
      player is told why: ServerSpellCastResult CasterNeedsLoS (0xA6, "Your target must be
      within line of sight", Spell4CastResult 166);
    * a telegraph's timed hit carries no line check (Kick), so it lands as before.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Telegraph}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode

  @tmp Path.join(System.tmp_dir!(), "bezgelor_sight_impact_#{System.unique_integer([:positive])}")
  # World 8's map is "smorettestworld" (World.assetPath), a test world with no spawns.
  @world 8
  @map "smorettestworld"

  # A Famished Boreal Snowstalker (Yeti auto-attack) shown as a Northern Wilds yeti (display
  # 22384, Yeti.M3: Default_Attack_L2R reaches its Hit 533 ms in).
  @snowstalker 11_441
  @yeti_display 22_384
  @yeti_attack 33_251
  @bolt 23_081
  # Pistol Shot (the Spellslinger's auto-attack, range 25): an instant hit on the primary target.
  @pistol_shot 435
  # Kick (Warrior, Spell4Base 38017): its damage row aims at its telegraph and lands at the
  # caster's Hit.
  @kick 38_017
  @caster_needs_los 0xA6
  @yaw 1.5

  setup do
    # A creature's cast goes to the players who have the creature (player views, on from 1.2.1); this test's
    # connection is no viewer, so it sees the whole zone, as the test was written (range 0).
    previous_view = Application.get_env(:bezgelor_world, :player_view)
    Application.put_env(:bezgelor_world, :player_view, range: 0.0)

    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)
    write_ridge()

    on_exit(fn ->
      if previous_view,
        do: Application.put_env(:bezgelor_world, :player_view, previous_view),
        else: Application.delete_env(:bezgelor_world, :player_view)

      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)

    :ok
  end

  # Grid (64, 64), x and z 0..512: ground at -100 and a 6 m ridge along x = 100..104 (the layout
  # of BezgelorData.Terrain, as Combat.SightTest).
  defp write_ridge do
    File.mkdir_p!(@tmp)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4
    cell_bytes = 17 * 17 * 2

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == 64 * 128 + 64, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * cell_bytes::little-32>>

    cells =
      for _cz <- 0..15, cx <- 0..15, into: <<>> do
        for _vz <- 0..16, vx <- 0..16, into: <<>> do
          x = cx * 32 + vx * 2
          height = if x >= 100 and x <= 104, do: -94.0, else: -100.0
          <<round((height + 2048) * 8)::little-16>>
        end
      end

    File.write!(Path.join(@tmp, @map <> ".bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      cells
    ])
  end

  # A passive yeti (it only fights back) at `position`, hostile to the Exile player (Faction 170).
  defp yeti(zone, position) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity = %{
          c.entity
          | creature_id: @snowstalker,
            display_info: @yeti_display,
            position: position,
            level: 3,
            health: 1_000,
            max_health: 1_000
        }

        # No deflect, so a hit that lands always lands (as Quest.ActivationItemsTest).
        entity = Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:ai, AI.new(position, wander_enabled: false))
        |> Map.put(:spawn_def, %{faction1: 170, faction2: 170, entity_type: 0})
        |> Map.put(:spawn_position, position)
        |> Map.put(:script_flags, %{passive: true})
      end)

    guid
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp health(zone, guid) do
    {:ok, %{health: health}} = Instance.get_entity(zone, guid)
    health
  end

  defp creature_health(zone, guid), do: Instance.get_creature(zone, guid).entity.health

  # The CastResults of the ServerSpellCastResults among `packets`.
  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      reader = PacketReader.new(data)
      {:ok, _client_id, reader} = PacketReader.read_uint32(reader)
      {:ok, _spell4_id, reader} = PacketReader.read_bits(reader, 18)
      {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
      result
    end
  end

  # The bolt's result rides in the ServerSpellGo sent at the cast (a direct hit has no ServerCombatLog
  # entry of its own), so its landing shows as the yeti turning on the player who hit it.
  defp landed?(packets), do: Enum.any?(packets, &match?({:server_entity_aggro_switch, _}, &1))

  describe "a creature's swing" do
    setup do
      zone =
        start_zone(world_id: @world, instance_id: 830_000 + System.unique_integer([:positive]))

      conn = connection()
      player = enter(zone, conn, position: {96.0, -100.0, 50.0}, luck: false)
      mob = yeti(zone, {94.0, -100.0, 50.0})
      BezgelorWorld.CreatureViewers.add(mob, conn)
      on_exit(fn -> BezgelorWorld.CreatureViewers.remove(mob, conn) end)
      {:ok, zone: zone, player: player, mob: mob}
    end

    defp swing(zone, mob, player) do
      send(
        zone_pid(zone),
        {:creature_delayed_cast, mob,
         %{spell4_id: @yeti_attack, target_id: player, user_initiated: false}}
      )

      # The Go: the blow connects 533 ms later.
      await_packet(:server_spell_go)
    end

    test "does not land on a player who steps behind a ridge before the blow connects", %{
      zone: zone,
      player: player,
      mob: mob
    } do
      full = health(zone, player)
      swing(zone, mob, player)
      # Over the ridge, 4 m from the yeti: in its reach, but the ridge covers the line.
      Instance.player_moved(zone, player, {106.0, -100.0, 50.0}, nil)
      packets = collect_packets(1_000)
      refute Enum.any?(packets, &match?({:server_spell_effect_result_announce, _}, &1))
      assert health(zone, player) == full, "the swing landed through the ridge"
    end

    test "lands on a player who steps along open ground", %{zone: zone, player: player, mob: mob} do
      full = health(zone, player)
      %{server_unique_id: cast_id} = SpellPacketDecode.go(swing(zone, mob, player))
      Instance.player_moved(zone, player, {96.0, -100.0, 52.0}, nil)

      assert %{server_unique_id: ^cast_id, target_id: ^player, results: [_]} =
               SpellPacketDecode.effect_result_announce(
                 await_packet(:server_spell_effect_result_announce)
               )

      assert eventually(fn -> health(zone, player) < full end, 2_000), "the swing did not land"
    end
  end

  describe "a player's missile" do
    setup do
      zone =
        start_zone(world_id: @world, instance_id: 840_000 + System.unique_integer([:positive]))

      player = enter(zone, connection(), position: {84.0, -100.0, 50.0})
      mob = yeti(zone, {98.0, -100.0, 50.0})
      {:ok, zone: zone, player: player, mob: mob}
    end

    defp shoot(zone, player, mob) do
      Instance.cast_spell(zone, player, %{spell4_id: @bolt, target_id: mob, user_initiated: false})

      await_packet(:server_spell_go)
    end

    test "does not land when the player steps behind a ridge while it flies, and says why", %{
      zone: zone,
      player: player,
      mob: mob
    } do
      shoot(zone, player, mob)
      # Over the ridge, 12 m from the yeti (the bolt's range is 20 m).
      Instance.player_moved(zone, player, {110.0, -100.0, 50.0}, nil)
      packets = collect_packets(1_500)
      assert @caster_needs_los in cast_results(packets)
      refute landed?(packets), "the bolt landed through the ridge"
      assert creature_health(zone, mob) == 1_000
    end

    test "lands on open ground", %{zone: zone, player: player, mob: mob} do
      shoot(zone, player, mob)
      Instance.player_moved(zone, player, {84.0, -100.0, 54.0}, nil)
      packets = collect_packets(1_500)
      # (A level 3 Warrior's bolt does no damage to it; the yeti turning on the player says it landed.)
      assert landed?(packets), "the bolt did not land"
      refute @caster_needs_los in cast_results(packets)
    end
  end

  describe "in Spell.Caster" do
    defp unit(type, guid, position, attrs) do
      Map.merge(
        %{
          guid: guid,
          type: type,
          entity_type: if(type == :player, do: 20, else: 0),
          position: position,
          rotation: {0.0, 0.0, 0.0},
          hit_radius: 1.0,
          faction: if(type == :player, do: 166, else: 171),
          level: 6,
          health: 5_000,
          max_health: 5_000,
          shield: 0,
          max_shield: 0,
          properties: %{35 => 100.0},
          alive?: true,
          vitals: %{},
          abilities: [],
          action_set: [],
          auras: []
        },
        attrs
      )
    end

    defp warrior(position),
      do:
        unit(:player, 0x2000_0001, position, %{
          rotation: {@yaw, 0.0, 0.0},
          class: 1,
          race: 1,
          sex: 0,
          properties: PlayerProperties.base(1, 6) |> Map.put(36, 100.0) |> Map.put(35, 100.0)
        })

    # The actions of the cast's first execution, in world 8 (the ridge's map).
    defp execute(request, caster, units) do
      world = %{
        world_id: @world,
        units_near: fn _position, _radius -> units end,
        unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
        random: fn
          95, 103 -> 100
          1, 10_000 -> 9_999
          lo, hi -> div(lo + hi, 2)
        end
      }

      {c, actions} = Caster.cast(Caster.new(), request, caster, 0)
      [{delay, id}] = for {:schedule, delay, id} <- actions, do: {delay, id}
      {_c, actions} = Caster.execute(c, id, caster, delay, world)
      actions
    end

    defp impacts(request, caster, units),
      do:
        for(
          {:impact, _ms, target, _landed, blocked} <- execute(request, caster, units),
          do: {target, blocked}
        )

    test "a player's instant shot the ridge covers as it executes: no hit, and CasterNeedsLoS" do
      me = warrior({84.0, -100.0, 50.0})
      behind = unit(:creature, 0x4000_0001, {110.0, -100.0, 50.0}, %{})
      actions = execute(%{spell4_id: @pistol_shot, target_id: behind.guid}, me, [behind])
      assert [[]] == for({:spell_success, @pistol_shot, hit} <- actions, do: hit -- [me.guid])

      assert [@caster_needs_los] ==
               cast_results(for {:to_caster, op, data} <- actions, do: {op, data})

      # On this side of the ridge it hits, and nothing is said.
      before = %{behind | position: {96.0, -100.0, 50.0}}
      actions = execute(%{spell4_id: @pistol_shot, target_id: before.guid}, me, [before])

      assert [[before.guid]] ==
               for({:spell_success, @pistol_shot, hit} <- actions, do: hit -- [me.guid])

      assert [] == cast_results(for {:to_caster, op, data} <- actions, do: {op, data})
    end

    test "a targeted swing carries the check; the creature has no one to tell" do
      victim = unit(:player, 0x2000_0001, {0.0, 0.0, 0.0}, %{unseen: MapSet.new()})

      mob =
        unit(:creature, 0x4000_0001, {2.0, 0.0, 0.0}, %{
          display_info: @yeti_display,
          creature_difficulty: 1
        })

      assert [{victim.guid, []}] ==
               impacts(%{spell4_id: @yeti_attack, target_id: victim.guid}, mob, [victim])
    end

    test "a player's targeted missile carries CasterNeedsLoS for the player" do
      target = unit(:creature, 0x4000_0001, {0.0, 0.0, 10.0}, %{})

      assert [{guid, [{:to_caster, :server_spell_cast_result, _payload}]}] =
               impacts(%{spell4_id: @bolt, target_id: target.guid}, warrior({0.0, 0.0, 0.0}), [
                 target
               ])

      assert guid == target.guid
    end

    test "a telegraph's timed hit carries none" do
      me = warrior({0.0, 0.0, 0.0})
      # 3 m ahead, in Kick's telegraph (as Spell.HitTimingTest).
      ahead = Telegraph.point_for_telegraph({0.0, 0.0, 0.0}, @yaw + :math.pi() / 2, 3.0)
      target = unit(:creature, 0x4000_0001, ahead, %{})

      assert [{target.guid, nil}] ==
               impacts(%{spell4_base_id: @kick, target_id: target.guid}, me, [target])
    end
  end
end

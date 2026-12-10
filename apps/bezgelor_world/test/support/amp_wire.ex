defmodule BezgelorWorld.AmpWire do
  @moduledoc """
  The wire harness the AMP and class-ability end-to-end tests share: create a character, log
  it in over a `TestClient` session, commit an AMP spec (`commit_packet/1`), read the AMP-gated
  SpellLevel rows (`gated_rows/1`) and the AMP lists that open them (`amp_list/2`), put a yeti
  in front of the player (`yeti_in_front/1`) and cast abilities at it (`cast_all/4`).

  The attributes below are the Northern Wilds position, the yeti creature ids and the resources
  topped up before each cast.
  """
  import ExUnit.Assertions, only: [assert: 1, refute: 1]

  alias BezgelorData.Store
  alias BezgelorDb.Characters
  alias BezgelorProtocol.{AbilityPackets, PacketReader, PacketWriter}
  alias BezgelorWorld.TestClient

  @position {4150.8, -724.1, -5382.8}
  @yetis [11945, 11948, 51126]

  # Resources to top up before each cast: Resource1 (Kinetic Energy, Psi
  # Points, Volatility, Actuators), Suit Power (8), Spell Power (9), Focus
  # (15), each clamped to the class's maximum. Resource1 fills completely:
  # Rampage needs 250 Kinetic Energy, which +100 only reached when Relentless
  # Strikes had landed before it, so a deflected strike failed the run.
  @resources [{6, 1000}, {8, 100}, {9, 100}, {15, 1000}]

  def create(ctx, class, opts \\ []) do
    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(ctx.account.id, %{
        realm_id: ctx.realm.id,
        name: "Kl25ss#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: class,
        level: Keyword.get(opts, :level, 25),
        faction_id: Keyword.get(opts, :faction, 167),
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    character
  end

  def log_in(ctx, character) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      # Creatures moving send ServerEntityCommand faster than the oracle checks
      # them over a long session; they're oracle-tested on their own (Gate's
      # SetPosition included: spell_effects oracle test).
      |> TestClient.skip_oracle([:server_entity_command])
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 120_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 180_000)
    client
  end

  def chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  # ClientCastSpell: cast id u32, bag index u16, target u32, ButtonPressed bit.
  def cast_packet(client_cast_id, bag_index, target, pressed?) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(client_cast_id)
    |> PacketWriter.write_uint16(bag_index)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_bits(if(pressed?, do: 1, else: 0), 1)
    |> PacketWriter.to_binary()
  end

  # The yeti closest to us, moved 4 units in front of the player and made
  # durable (it would die long before the last ability).
  def yeti_in_front(character) do
    zone = {426, 1}
    player = BezgelorCore.EntityId.player(character.id)
    {:ok, entity} = BezgelorWorld.Zone.Instance.get_entity(zone, player)
    {x, y, z} = entity.position
    yaw = case entity.rotation do
      {yaw, _, _} when is_number(yaw) -> yaw
      _ -> 0.0
    end

    front = {x - :math.sin(yaw) * 4.0, y, z - :math.cos(yaw) * 4.0}

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 150.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis))

    :ok =
      BezgelorWorld.Zone.Instance.update_creature(zone, yeti.entity.guid, fn c ->
        %{
          c
          | entity: %{c.entity | position: front, health: 1_000_000, max_health: 1_000_000},
            ai: BezgelorCore.AI.new(front, wander_enabled: false)
        }
      end)

    yeti.entity.guid
  end

  # Abilities from SpellLevel (levels 16-25) as Spell4Base ids, with their bag
  # index (position in the ability list the server gave the client).
  def class_abilities(character) do
    known = AbilityPackets.abilities(character)

    character.class
    |> Store.get_class_spell_levels()
    |> Enum.filter(&(&1.characterLevel in 16..25 and &1.prerequisiteId == 0))
    |> Enum.flat_map(fn entry ->
      with {:ok, spell4} <- Store.get(:spells, entry.spell4Id),
           index when is_integer(index) <- Enum.find_index(known, &(&1 == spell4.base_spell_id)) do
        [{spell4.base_spell_id, spell4, index}]
      else
        _ -> []
      end
    end)
    |> Enum.uniq_by(&elem(&1, 0))
  end

  def cast_result(payload) do
    reader = PacketReader.new(payload)
    {:ok, client_id, reader} = PacketReader.read_uint32(reader)
    {:ok, spell4, reader} = PacketReader.read_bits(reader, 18)
    {:ok, result, _} = PacketReader.read_bits(reader, 9)
    {client_id, spell4, result}
  end

  def charge_release?(spell4), do: BezgelorWorld.Spell.CastMethod.of(spell4) == 7

  # Cast every ability; returns [{base, spell4_id, description, outcome, ops, hits}]: `hits` the
  # Spell4 ids of the damage and deflect combat-log entries from the player to the yeti.
  # A class that dies mid-run becomes a ghost, and a ghost's casts get no answer
  # (Zone.Instance.update_caster/3), so every later ability would time out after
  # 180 s (as in kit_auras_test). Before each cast the player wakes up if dead
  # and is back at full health.
  def keep_alive(player) do
    zone = {426, 1}

    case BezgelorWorld.Zone.Instance.get_entity(zone, player) do
      {:ok, %{health: 0}} ->
        # ClientResurrectAccept 0x01: Wake Here.
        BezgelorWorld.Zone.Instance.resurrect(zone, player, 0x01)

        BezgelorWorld.TestHelpers.wait_until(
          fn -> match?({:ok, %{health: h}} when h > 0, BezgelorWorld.Zone.Instance.get_entity(zone, player)) end,
          5_000
        )

      _ ->
        :ok
    end

    :ok = BezgelorWorld.Zone.Instance.update_entity(zone, player, &%{&1 | health: &1.max_health})
  end

  def cast_all(client, character, target, abilities \\ nil) do
    (abilities || class_abilities(character))
    |> Enum.with_index(1)
    |> Enum.map_reduce(client, fn {{base, spell4, index}, n}, client ->
      keep_alive(BezgelorCore.EntityId.player(character.id))

      client =
        Enum.reduce(@resources, client, fn {vital, amount}, client ->
          chat(client, "!character resource #{vital} #{amount}")
        end)

      client = TestClient.send_packet(client, :client_cast_spell, cast_packet(n, index, target, true))

      # The oracle checks every packet (creatures moving send many), so the
      # client lags the server: wait for this cast's own answer.
      {client, outcome} = await_cast(client, n, spell4.id, now_ms() + 180_000)

      {client, charged} =
        if outcome == :started and charge_release?(spell4) do
          {client, _} = TestClient.expect(client, :server_spell_threshold_start, 120_000)
          {client, _} = TestClient.expect(client, :server_spell_threshold_update, 120_000)

          {TestClient.send_packet(client, :client_cast_spell, cast_packet(n, index, target, false)),
           [:server_spell_threshold_start, :server_spell_threshold_update]}
        else
          {client, []}
        end

      # What follows from it (pulses, phases, proxies): 3.5 s of game time.
      Process.sleep(3_500)
      {client, packets} = TestClient.collect(client, 2_000)
      # `{:started, spell4_id}` for every ServerSpellStart (the cast's own, its proxies) and
      # for the ServerSpellConfirmCast of this press (the pressed spell itself, #393).
      # (The inbox holds everything since the last cast: await_cast/4 doesn't clear it.)
      # In arrival order, so the press's own confirmation comes before its proxies' starts.
      started =
        for packet <- packets,
            id <-
              (case packet do
                 {:server_spell_start, payload} -> [start_spell(payload)]
                 {:server_spell_confirm_cast, <<^n::little-32, _::binary>>} -> [spell4.id]
                 _ -> []
               end),
            do: {:started, id}
      ops = charged ++ Enum.map(packets, &elem(&1, 0)) ++ started
      hits = []
      {{base, spell4.id, spell4.description, outcome, ops, hits}, TestClient.clear(client)}
    end)
  end

  def now_ms, do: System.monotonic_time(:millisecond)

  # Until a ServerSpellStart for `spell4_id` (uint32 cast id, then the Spell4
  # id in 18 bits), the ServerSpellConfirmCast of client cast `n` (the client's own
  # object for the press, #393) or a ServerSpellCastResult for client cast `n`.
  def await_cast(client, n, spell4_id, deadline) do
    {client, packets} = TestClient.collect(client, 500)

    started? =
      Enum.any?(packets, fn
        {:server_spell_start, payload} -> start_spell(payload) == spell4_id
        {:server_spell_confirm_cast, <<client_cast_id::little-32, _::binary>>} -> client_cast_id == n
        _ -> false
      end)

    results =
      for {:server_spell_cast_result, payload} <- packets,
          {^n, _spell, result} <- [cast_result(payload)],
          do: result

    cond do
      started? -> {client, :started}
      results != [] -> {client, {:rejected, results}}
      now_ms() > deadline -> {client, {:rejected, :timeout}}
      true -> await_cast(client, n, spell4_id, deadline)
    end
  end

  def start_spell(payload) do
    reader = PacketReader.new(payload)
    {:ok, _cast_id, reader} = PacketReader.read_uint32(reader)
    {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
    spell4
  end

  # [{spell4_id, amp_id}] of the class's AMP-gated rows
  def gated_rows(class) do
    for entry <- Store.get_class_spell_levels(class),
        entry.prerequisiteId != 0,
        {:ok, %{prerequisiteTypeId0: 227, objectId0: amp}} <- [Store.get_prerequisite(entry.prerequisiteId)],
        do: {entry.spell4Id, amp}
  end

  # The gated AMPs plus enough AMPs of their categories' lower rings to open the rings they sit in.
  def amp_list(class, gated_amps) do
    categories =
      for amp <- gated_amps do
        {:ok, row} = BezgelorData.Amps.get(amp)
        row.eldanAugmentationCategoryId
      end

    fillers =
      for category <- Enum.uniq(categories) do
        candidates =
          class
          |> BezgelorData.Amps.catalog()
          |> Enum.filter(
            &(&1.eldanAugmentationCategoryId == category and &1.categoryTier <= 1 and
                &1.eldanAugmentationIdRequired == 0 and &1.item2IdUnlock == 0 and &1.id not in gated_amps)
          )
          |> Enum.sort_by(&{&1.categoryTier, &1.id})

        Enum.reduce_while(candidates, [], fn amp, acc ->
          if BezgelorData.Amps.category_power(acc, category, 1) >= 11, do: {:halt, acc}, else: {:cont, [amp.id | acc]}
        end)
      end

    List.flatten(fillers) ++ gated_amps
  end

  @doc """
  A legal AMP set that holds `amps` and costs little: their `eldanAugmentationIdRequired` chains,
  then the cheapest AMPs that open the rings they sit in (ring 2 at `tier2CostAmount00` power on
  ring 1, ring 3 at `tier3CostAmount00` on rings 1 and 2). Greedy, so an upper bound on the least
  power such a set takes, checked by `Amps.validate/2` with power to spare; `nil` when none is found.
  """
  def cheapest_set(class, amps) do
    set = amps |> Enum.flat_map(&required_chain(&1, [&1])) |> Enum.uniq()

    set =
      Enum.reduce(set, set, fn id, set ->
        {:ok, amp} = BezgelorData.Amps.get(id)
        {:ok, cat} = Store.get_eldan_category(amp.eldanAugmentationCategoryId)

        set =
          if amp.categoryTier >= 1,
            do: fill_ring(class, set, amp.eldanAugmentationCategoryId, 0, cat.tier2CostAmount00),
            else: set

        if amp.categoryTier >= 2,
          do: fill_ring(class, set, amp.eldanAugmentationCategoryId, 1, cat.tier3CostAmount00),
          else: set
      end)

    ctx = %{class: class, level: 50, bonus_power: 1000, unlocked: set}
    if BezgelorData.Amps.validate(set, ctx) == :ok, do: set
  end

  defp required_chain(id, acc) do
    case BezgelorData.Amps.get(id) do
      {:ok, %{eldanAugmentationIdRequired: req}} ->
        if req != 0 and req not in acc, do: required_chain(req, [req | acc]), else: acc

      _ ->
        acc
    end
  end

  # Add AMPs of `category` up to ring `ring` until those rings hold `need` power: the largest that
  # still fits the missing power, else the cheapest.
  defp fill_ring(class, set, category, ring, need) do
    candidates =
      class
      |> BezgelorData.Amps.catalog()
      |> Enum.filter(
        &(&1.eldanAugmentationCategoryId == category and &1.categoryTier <= ring and
            &1.eldanAugmentationIdRequired == 0 and &1.item2IdUnlock == 0 and &1.powerCost > 0 and
            &1.id not in set)
      )
      |> Enum.sort_by(&{&1.powerCost, &1.id})

    Enum.reduce_while(1..30, {set, candidates}, fn _, {set, candidates} ->
      missing = need - BezgelorData.Amps.category_power(set, category, ring)

      if missing <= 0 or candidates == [] do
        {:halt, {set, candidates}}
      else
        pick = Enum.find(Enum.reverse(candidates), &(&1.powerCost <= missing)) || hd(candidates)
        {:cont, {set ++ [pick.id], List.delete(candidates, pick)}}
      end
    end)
    |> elem(0)
  end

  @doc "ServerAmpList: `{spec_index, [amp_id]}`."
  def decode_amp_list(data) do
    {:ok, spec, r} = PacketReader.read_bits(PacketReader.new(data), 3)
    {:ok, count, r} = PacketReader.read_bits(r, 7)

    {amps, _} =
      Enum.map_reduce(List.duplicate(0, count), r, fn _, r ->
        {:ok, amp, r} = PacketReader.read_uint16(r)
        {amp, r}
      end)

    {spec, amps}
  end

  @doc "Checks the removal packets and the vacated learned slot, returning its index."
  def assert_ability_removed(packets, before_slots, after_slots, base) do
    slot = Enum.find_index(before_slots, &(&1 == base))
    assert is_integer(slot)

    refute Keyword.has_key?(packets, :server_item_delete)
    assert [remove] = Keyword.get_values(packets, :server_ability_remove)
    assert {:ok, 4, reader} = PacketReader.read_bits(PacketReader.new(remove), 9)
    assert {:ok, ^slot, _reader} = PacketReader.read_bits(reader, 32)

    updates = Enum.map(Keyword.get_values(packets, :server_spell_update), &spell_update_fields/1)
    assert {base, 0, 4, false} in updates

    assert Enum.at(after_slots, slot) == {:vacant, base}
    assert AbilityPackets.learned_at(after_slots, slot) == nil
    slot
  end

  defp spell_update_fields(data) do
    {:ok, base, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, tier, reader} = PacketReader.read_bits(reader, 4)
    {:ok, spec, reader} = PacketReader.read_bits(reader, 3)
    {:ok, activated, _reader} = PacketReader.read_bits(reader, 1)
    {base, tier, spec, activated == 1}
  end

  @doc "ServerAbilityPoints: `{available, total}`."
  def decode_ability_points(data) do
    {:ok, available, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, total, _} = PacketReader.read_uint32(r)
    {available, total}
  end

  @doc "ServerAmpPowerUpdate: the bonus power (16 bits)."
  def decode_amp_power(data) do
    {:ok, bonus, _} = PacketReader.read_bits(PacketReader.new(data), 16)
    bonus
  end

  def commit_packet(amps) do
    amps
    |> Enum.reduce(PacketWriter.new() |> PacketWriter.write_bits(length(amps), 7), &PacketWriter.write_uint16(&2, &1))
    |> PacketWriter.to_binary()
  end
end

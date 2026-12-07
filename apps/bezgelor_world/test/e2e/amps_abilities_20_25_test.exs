defmodule BezgelorWorld.E2E.AmpsAbilities20To25Test do
  @moduledoc """
  Levels 20 to 25 of the six classes in both factions, one level at a time over the real wire
  (docs/design/abilities-amps-20-25.md, plan docs/plans/2026-11-01-amp-per-class-tests.md units 4 to 7).

  A level 20 character logs in and the GM `character level` command raises it to 21, 22, 23, 24 and 25
  in turn, so the level-up path runs once per level. At every level:

    * the tier points the client is told are the formula's (`Abilities.tier_points/1`, nothing spent)
      and the AMP power update is sent;
    * the abilities SpellLevel grants at that level (levels 22 and 24: two each, none gated) reach the
      spell book (`ServerItemAdd`, `ServerSpellUpdate`) and the zone's list;
    * a set of AMPs that spends exactly the level's power is committed over the wire
      (`ClientCommitAmpSpec`) and accepted with its augment spells on the player; a set one power over is
      refused;
    * one of the class's three AMP-gated abilities (level 16, 13 power each with the ring openers) is
      held at a time: taken at 20, swapped for the next at 23 and 24, respecced out and taken again at 25.

  Power is never given as a bonus: the character has the level's power only. At level 25 the abilities
  of the band and the gated one held are cast at a yeti. Excluded from the default suite with `:sweep`
  (and by `:database` when PostgreSQL is absent):
  `mix test test/e2e/amps_abilities_20_25_test.exs --include sweep`.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.{Abilities, Amps, Store}
  alias BezgelorDb.{Accounts, Inventory, Realms}
  alias BezgelorProtocol.{AbilityPackets, PacketWriter, TcpListener}
  alias BezgelorWorld.{TestClient, Zone}

  import BezgelorWorld.AmpWire

  @moduletag :sweep
  @moduletag timeout: 1_800_000

  @classes [
    {1, "Warrior"},
    {2, "Engineer"},
    {3, "Esper"},
    {4, "Medic"},
    {5, "Stalker"},
    {7, "Spellslinger"}
  ]
  @factions [{166, "Exile"}, {167, "Dominion"}]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_amps_20_25_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_amps_20_25_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_amps_20_25_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    # the database holds the action sets and the credits (the zone tests use the memory store)
    Application.put_env(:bezgelor_world, :ability_store, :db)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      Application.put_env(:bezgelor_world, :ability_store, :memory)
    end)

    email = "amps2025#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, account: account, email: email, session_key: session_key, realm: realm}
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp zone_info(character) do
    pid = GenServer.whereis(Zone.Instance.via_tuple(426, 1))
    :sys.get_state(pid).player_info[BezgelorCore.EntityId.player(character.id)]
  end

  defp credits(character), do: Inventory.money(character.id)[1]

  # Everything the server sends for one request: wait for `opcode`, then a moment for the rest.
  # Returns the client (inbox cleared) and the packets, the awaited one included.
  defp settle(client, opcode) do
    {client, payload} = TestClient.expect(client, opcode, 60_000)
    {client, rest} = TestClient.collect(client, 1_500)
    {TestClient.clear(client), [{opcode, payload} | rest]}
  end

  defp count(packets, opcode), do: Enum.count(packets, &(elem(&1, 0) == opcode))
  defp payload(packets, opcode), do: for({^opcode, data} <- packets, do: data) |> List.last()

  defp level_to(client, level) do
    {client, packets} = settle(chat(client, "!character level #{level}"), :server_ability_points)
    {client, packets}
  end

  defp commit(client, amps) do
    client = TestClient.send_packet(client, :client_commit_amp_spec, commit_packet(amps))
    {client, packets} = settle(client, :server_amp_list)
    {0, listed} = decode_amp_list(payload(packets, :server_amp_list))
    {client, packets, listed}
  end

  defp respec(client, type, value) do
    bits =
      PacketWriter.new()
      |> PacketWriter.write_bits(0, 3)
      |> PacketWriter.write_bits(type, 3)
      |> PacketWriter.write_uint32(value)

    client = TestClient.send_packet(client, :client_respec_amps, PacketWriter.to_binary(bits))
    settle(client, :server_amp_list)
  end

  # The AMPs the bot would take with the power it has: cheapest ring first, any that is legal and
  # fits, so a set that grows with the level. The class's gate AMPs are left out (they grant
  # abilities), as are AMPs without an augment spell or that need an inlaid item.
  defp spend(class, level, taken) do
    gates = for {_spell4, amp} <- gated_rows(class), do: amp
    ctx = %{class: class, level: level, bonus_power: 0, unlocked: []}

    class
    |> Amps.catalog()
    |> Enum.filter(
      &(&1.powerCost > 0 and &1.spell4IdAugment != 0 and &1.item2IdUnlock == 0 and
          &1.id not in gates)
    )
    |> Enum.sort_by(&{&1.categoryTier, &1.powerCost, &1.id})
    |> Enum.reduce(taken, fn amp, taken ->
      if amp.id in taken or Amps.validate(taken ++ [amp.id], ctx) != :ok,
        do: taken,
        else: taken ++ [amp.id]
    end)
  end

  # An AMP that would take the set one power over the level's, otherwise legal.
  defp over_power(class, level, taken) do
    ctx = %{class: class, level: level, bonus_power: 0, unlocked: []}

    class
    |> Amps.catalog()
    |> Enum.filter(&(&1.powerCost > 0 and &1.item2IdUnlock == 0 and &1.id not in taken))
    |> Enum.find_value(fn amp ->
      case Amps.validate(taken ++ [amp.id], ctx) do
        {:error, :not_enough_power, nil} -> taken ++ [amp.id]
        _ -> nil
      end
    end)
  end

  defp base_of(spell4_id), do: AbilityPackets.spell4_base(spell4_id)

  # The Spell4 ids of the lasting augment spells a set should put on the player: the AMPs' own, less
  # the abilities that five gate AMPs name as their augment (the player casts those).
  defp augment_spells(class, amps) do
    abilities = for {spell4, _amp} <- gated_rows(class), do: spell4
    BezgelorWorld.Zone.SpecHooks.amp_spells(amps) -- abilities
  end

  # What the server holds for the player after a step; asserts the zone's view against the rules.
  defp check_state(character, class, level, amps) do
    info = zone_info(character)
    assert info.spec.sets[0].amps == amps
    gated = for {spell4, amp} <- gated_rows(class), do: {base_of(spell4), amp}

    # Only occupied slots count as active learned abilities.
    expected = AbilityPackets.abilities(%{class: class, level: level, id: nil}, amps)
    assert Enum.sort(AbilityPackets.present(info.spells.abilities)) == Enum.sort(expected)

    for {base, amp} <- gated do
      assert base in expected == amp in amps,
             "gate AMP #{amp}: ability #{base} in list #{inspect(base in expected)}"
    end

    info
  end

  defp assert_auras(info, class, _level, amps) do
    on_player = info.auras |> Map.values() |> Enum.map(& &1.spell4_id)

    for spell4 <- augment_spells(class, amps) do
      effects = Store.get_spell4_effects(spell4)

      # A lasting property modifier (0x0B) must be on the player; the others are reported.
      if Enum.any?(effects, &(Map.get(&1, :effectType) == 0x0B)),
        do: assert(spell4 in on_player, "augment spell #{spell4} is not on the player")
    end
  end

  # the ungated abilities SpellLevel grants at a level (Spell4Base ids)
  defp new_at(class, level) do
    for e <- Store.get_class_spell_levels(class),
        e.characterLevel == level,
        e.prerequisiteId == 0,
        uniq: true,
        do: base_of(e.spell4Id)
  end

  # a level step: points, power update, and the abilities that arrive
  defp step(client, character, class, level, amps) do
    {client, packets} = level_to(client, level)
    points = Abilities.tier_points(level)

    assert {^points, ^points} =
             packets |> payload(:server_ability_points) |> decode_ability_points()

    assert 0 = packets |> payload(:server_amp_power_update) |> decode_amp_power()
    assert Abilities.amp_power(level) == level - 3
    new = new_at(class, level)
    assert count(packets, :server_item_add) == length(new)
    assert count(packets, :server_spell_update) == length(new)
    info = check_state(character, class, level, amps)

    if new != [],
      do: assert(Enum.take(info.spells.abilities, -length(new)) |> Enum.sort() == Enum.sort(new))

    {client, info}
  end

  # a set spending exactly the level's power: accepted, no charge, auras on the player; one over: refused
  defp spend_all(client, character, class, level, from) do
    full = spend(class, level, from)
    power = Abilities.amp_power(level)

    assert Amps.power_used(full) == power,
           "greedy set spends #{Amps.power_used(full)} of #{power}"

    before = credits(character)
    {client, packets, listed} = commit(client, full)
    assert Enum.sort(listed) == Enum.sort(full)
    assert credits(character) == before, "growing the set is free"
    assert count(packets, :server_item_add) == 0
    info = check_state(character, class, level, full)
    assert_auras(info, class, level, full)

    {client, _packets, listed} = commit(client, over_power(class, level, full))
    assert listed == full
    check_state(character, class, level, full)
    {client, full}
  end

  defp run_class(ctx, class, name, faction) do
    gated = gated_rows(class)
    assert length(gated) == 3
    gate_amps = Enum.map(gated, &elem(&1, 1))
    [g1, g2, g3] = gate_amps
    [g1_base, g2_base, g3_base] = Enum.map(gated, fn {spell4, _amp} -> base_of(spell4) end)
    sets = Map.new(gate_amps, &{&1, cheapest_set(class, [&1])})

    assert Enum.all?(sets, fn {_amp, set} -> is_list(set) and Amps.power_used(set) == 13 end),
           inspect(sets)

    character = create(ctx, class, level: 20, faction: faction)
    {:ok, _} = Inventory.modify_currency(character.id, :gold, 1_000_000)

    client = log_in(ctx, character)
    {client, login} = TestClient.collect(client, 2_000)

    # ---- level 20: power 17, points 11; the gate AMP and spare power ------------------------------------
    assert Abilities.amp_power(20) == 17
    assert {11, 11} = login |> payload(:server_ability_points) |> decode_ability_points()
    client = TestClient.clear(client)
    check_state(character, class, 20, [])

    {client, packets, listed} = commit(client, sets[g1])
    assert Enum.sort(listed) == Enum.sort(sets[g1])
    assert count(packets, :server_item_add) == 1
    check_state(character, class, 20, sets[g1])
    {client, held} = spend_all(client, character, class, 20, sets[g1])
    slots_20 = zone_info(character).spells.abilities
    assert g1_base in slots_20

    # ---- level 21: power 18, points 12; nothing new to learn, the set grows by one power -----------------
    {client, _info} = step(client, character, class, 21, held)
    {client, held} = spend_all(client, character, class, 21, held)

    # ---- level 22: power 19, points 13; the level's two abilities arrive -------------------------------------
    assert length(new_at(class, 22)) == 2
    {client, _info} = step(client, character, class, 22, held)
    {client, held} = spend_all(client, character, class, 22, held)

    # ---- level 23: power 20, points 14; swap the gated ability for the second one ------------------------
    {client, _info} = step(client, character, class, 23, held)
    {client, packets, listed} = commit(client, sets[g2])
    assert Enum.sort(listed) == Enum.sort(sets[g2])
    assert count(packets, :server_item_add) == 1
    info = check_state(character, class, 23, sets[g2])
    g1_slot = assert_ability_removed(packets, slots_20, info.spells.abilities, g1_base)

    {client, held} = spend_all(client, character, class, 23, sets[g2])

    # ---- level 24: power 21, points 15; two abilities after the reserved slot; the third gate AMP ----
    assert length(new_at(class, 24)) == 2
    {client, info} = step(client, character, class, 24, held)
    assert Enum.at(info.spells.abilities, g1_slot) == {:vacant, g1_base}
    {client, packets, listed} = commit(client, sets[g3])
    assert Enum.sort(listed) == Enum.sort(sets[g3])
    assert count(packets, :server_item_add) == 1
    swapped = check_state(character, class, 24, sets[g3])
    assert_ability_removed(packets, info.spells.abilities, swapped.spells.abilities, g2_base)
    {client, held} = spend_all(client, character, class, 24, sets[g3])

    # ---- level 25: power 22, points 16; a full respec takes the gated ability out, then it comes back ------
    {client, info} = step(client, character, class, 25, held)
    before_respec = info.spells.abilities
    before = credits(character)
    {client, packets} = respec(client, 0, 0)
    assert {0, []} = decode_amp_list(payload(packets, :server_amp_list))

    assert before - credits(character) ==
             Abilities.respec_price(:power, 25, Amps.power_used(held))

    info = check_state(character, class, 25, [])
    assert_ability_removed(packets, before_respec, info.spells.abilities, g3_base)
    assert Enum.at(info.spells.abilities, g1_slot) == {:vacant, g1_base}

    assert info.auras
           |> Map.values()
           |> Enum.all?(&(&1.spell4_id not in augment_spells(class, held)))

    {client, packets, listed} = commit(client, sets[g1])
    assert Enum.sort(listed) == Enum.sort(sets[g1])
    assert count(packets, :server_item_add) == 1
    regranted = check_state(character, class, 25, sets[g1])
    assert regranted.spells.abilities == List.replace_at(info.spells.abilities, g1_slot, g1_base)
    {client, full} = spend_all(client, character, class, 25, sets[g1])
    assert Amps.power_used(full) == 22

    # ---- cast what the band gave: the abilities of levels 22 and 24 and the gated one held -----------------
    {client, _} = TestClient.collect(client, 500)
    client = TestClient.clear(client)
    info = check_state(character, class, 25, full)

    abilities =
      for e <- Store.get_class_spell_levels(class),
          e.characterLevel in 21..25 or e.prerequisiteId != 0,
          {:ok, spell4} <- [Store.get(:spells, e.spell4Id)],
          index = Enum.find_index(info.spells.abilities, &(&1 == spell4.base_spell_id)),
          is_integer(index),
          uniq: true,
          do: {spell4.base_spell_id, spell4, index}

    # 1 gated + the ungated ones of 22 and 24
    assert length(abilities) == 1 + length(new_at(class, 22)) + length(new_at(class, 24))
    target = yeti_in_front(character)
    {outcomes, client} = cast_all(client, character, target, abilities)
    TestClient.close(client)

    IO.puts("\n#{name} (#{faction}):")

    for {base, id, description, outcome, _ops, _hits} <- outcomes,
        do: IO.puts("  #{base}/#{id} #{description}: #{inspect(outcome)}")

    assert Enum.all?(outcomes, &(elem(&1, 3) == :started)), inspect(outcomes)
  end

  for {class, name} <- @classes, {faction, faction_name} <- @factions do
    test "#{name} (#{faction_name}) from level 20 to 25, one level at a time", ctx do
      run_class(ctx, unquote(class), unquote(name), unquote(faction))
    end
  end
end

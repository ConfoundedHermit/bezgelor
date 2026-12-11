defmodule BezgelorWorld.Quest.ActivationItemsTest do
  @moduledoc """
  Quest-gated items nothing supplies, end to end with real data: "Fiery Vengeance" (4743,
  level 11) asks to burn three Cartel Slaver Shacks (objective 6553, ActivateTargetGroupChecklist,
  TargetGroup 2187 = creatures 17397/17398/17399). The shacks have no activate spell; the quest
  text names the incendiary grenade, item 12444, whose Item2 `quest2IdActivationRequired` is 4743
  and whose ItemSpecial casts spell 26663 with one Activate effect. Nothing else hands the item
  out, so accepting the quest gives it (a design, docs/design/designed-values.md, Quests).

  Using the item on a shack (ClientItemUse with the unit as the target) credits the objective; the
  same shack doesn't count twice; three shacks achieve the quest. A second accept doesn't stack a
  second grenade. A quest Accepted without its grenade (taken with the bags full) gets it at the next
  bag change that leaves room, or the next zone change.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.ItemUseHandler
  alias BezgelorWorld.{CreatureViewers, Inventory}
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 4743
  @item 12_444
  @spell 26_663
  @giver 17_402
  # An item with no use spell and no quest: a filler for the bags.
  @filler 17_581
  @shacks [17_397, 17_398, 17_399]

  @pos {1000.0, -800.0, 1000.0}

  setup do
    {:ok, account} =
      Accounts.create_account(
        "activation#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "Activation",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Burner#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 51,
        world_zone_id: 1
      })

    world_id = 930_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    # The quest's accept prerequisite (7467) is an OR of quest 4737's states: completed satisfies it.
    MemoryStore.save_quest(character.id, %{
      id: 4737,
      state: 3,
      flags: 0,
      objectives: [],
      reset: nil
    })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(character.id)
    end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: 11,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    char = %{id: character.id, class: 1, race: 1, level: 11, total_xp: 0, faction_id: 167}
    connection = fake_connection()
    :ok = Instance.enter({world_id, 1}, entity, char, connection)

    state = %{
      session_data: %{
        character_id: character.id,
        world_id: world_id,
        instance_id: 1,
        entity_guid: guid
      }
    }

    {:ok,
     character: character, state: state, zone: {world_id, 1}, guid: guid, connection: connection}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp offset({x, y, z}, n), do: {x + n * 2.0, y, z}

  defp spawn_creature(zone, creature_id, position, faction \\ 171) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 1000}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: 0})
        |> Map.put(:spawn_position, position)
      end)

    guid
  end

  # Puts items with no use spell and no quest into the bags until they are full.
  defp fill_bags(character_id, model \\ nil) do
    model = model || Inventory.load(character_id)

    case Inventory.create(model, @filler, 1, :loot) do
      {:ok, model} -> fill_bags(character_id, model)
      {:error, :item_inventory_full} -> {:ok, _} = Inventory.commit(model)
    end
  end

  defp bag_items(character_id), do: BezgelorDb.Inventory.get_items(character_id, :bag)

  defp item_count(character_id, item_id) do
    for i <- bag_items(character_id),
        i.item_id == item_id,
        reduce: 0,
        do: (acc -> acc + i.quantity)
  end

  defp objective(character_id, index) do
    case MemoryStore.dump(character_id).quests[@quest] do
      %{objectives: objectives} -> Enum.at(objectives, index, 0)
      _ -> nil
    end
  end

  # ClientItemUse: CastingId, Location (bags), TargetUnitId, no target location, position.
  defp use_item(state, slot, target) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(target)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    ItemUseHandler.handle(payload, state)
  end

  defp use_on(state, character_id, creature_guid) do
    %{slot: slot} = Enum.find(bag_items(character_id), &(&1.item_id == @item))
    use_item(state, slot, creature_guid)
  end

  # The grenade's spell has a cooldown and a cast still going refuses the next press:
  # press it again until it lands (a player waits the cooldown out).
  # A press right after the previous cast is refused (the spell's cooldown, or a cast
  # still going): a player waits it out, so press it again until it lands.
  defp use_until(state, character_id, creature_guid, fun, tries \\ 5) do
    use_on(state, character_id, creature_guid)
    gave = poll_until(fun, 1_000)

    cond do
      gave -> :ok
      tries > 1 -> use_until(state, character_id, creature_guid, fun, tries - 1)
      true -> flunk("the item never credited the objective at #{inspect(creature_guid)}")
    end
  end

  # Press the item until the server runs its spell (ServerSpellGo), so a press the cooldown
  # refused isn't mistaken for one that landed.
  defp use_confirmed(state, character_id, creature_guid, tries \\ 5) do
    use_on(state, character_id, creature_guid)

    receive do
      {:sent, :server_spell_go, _} -> :ok
    after
      700 ->
        if tries > 1 do
          use_confirmed(state, character_id, creature_guid, tries - 1)
        else
          flunk("the item never cast on #{inspect(creature_guid)}")
        end
    end
  end

  defp poll_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    poll(fun, deadline)
  end

  defp poll(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(50) && poll(fun, deadline)
    end
  end

  test "accepting the quest gives the grenade, and its use on three shacks achieves the quest", %{
    character: character,
    state: state,
    zone: zone,
    guid: guid
  } do
    # The data the rule rests on.
    {:ok, info} = Info.get(@quest)
    assert Info.activation_items(info) == [@item]
    assert BezgelorData.Store.item_quest_activation_required(@item) == @quest
    assert %{spell4IdOnActivate: @spell} = BezgelorData.Store.get_item_special(@item)

    # The bot's plan for the checklist objective uses the item on the shacks, since none
    # of them can be activated.
    objective = Enum.find(info.objectives, &(&1.type == 14))
    assert BezgelorWorld.DayOne.Knowledge.plan(objective) == {:use_item, @item, @shacks}

    # A giver in view; accepting a second time is refused, so nothing stacks.
    spawn_creature(zone, @giver, offset(@pos, 1))
    Instance.quest_accept(zone, guid, @quest)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert item_count(character.id, @item) == 1

    # One grenade per accept, however many times the offer is taken.
    Instance.quest_accept(zone, guid, @quest)
    Process.sleep(300)
    assert item_count(character.id, @item) == 1

    shacks =
      for {creature_id, n} <- Enum.with_index(@shacks, 1),
          do: spawn_creature(zone, creature_id, offset(@pos, n))

    # The first shack: the grenade credits objective 0.
    use_on(state, character.id, Enum.at(shacks, 0))
    wait_until(fn -> objective(character.id, 0) == 1 end)
    assert objective(character.id, 0) == 1

    # The same shack again: the spell runs, but there is no second credit (the unit is
    # spent for the player).
    use_confirmed(state, character.id, Enum.at(shacks, 0))
    Process.sleep(500)
    assert objective(character.id, 0) == 1

    # The other two shacks complete the objective, and the quest.
    for index <- [1, 2] do
      use_until(state, character.id, Enum.at(shacks, index), fn ->
        objective(character.id, 0) >= index + 1
      end)
    end

    assert objective(character.id, 0) == 3
    assert MemoryStore.dump(character.id).quests[@quest].state == 2
    # The grenade is a quest clicky: using it costs nothing.
    assert item_count(character.id, @item) == 1
  end

  test "the grenade reports its hit and lets the flames play before hiding the spent shack", %{
    character: character,
    state: state,
    zone: zone,
    guid: guid,
    connection: connection
  } do
    spawn_creature(zone, @giver, offset(@pos, 1))
    Instance.quest_accept(zone, guid, @quest)
    wait_until(fn -> item_count(character.id, @item) == 1 end)

    shack = spawn_creature(zone, 17_398, offset(@pos, 2))
    CreatureViewers.add(shack, connection)
    on_exit(fn -> CreatureViewers.remove(shack, connection) end)

    use_on(state, character.id, shack)
    wait_until(fn -> objective(character.id, 0) == 1 end)

    assert_receive {:sent, :server_spell_go, payload}

    assert [%{unit_id: ^shack, flags: flags, effects: [%{spell4_effect_id: 43_805}]}] =
             SpellPacketDecode.go(payload).targets

    assert Bitwise.band(flags, 0x04) == 0x04
    refute_receive {:sent, :server_entity_destroy, <<^shack::little-32, _::binary>>}, 150
    assert_receive {:sent, :server_entity_destroy, <<^shack::little-32, _::binary>>}, 3_000
  end

  test "a quest whose supplied item the bags cannot hold is refused, and nothing is accepted", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    spawn_creature(zone, @giver, offset(@pos, 1))
    fill_bags(character.id)

    Instance.quest_accept(zone, guid, @quest)
    Process.sleep(300)

    assert item_count(character.id, @item) == 0
    refute MemoryStore.dump(character.id) |> get_in([:quests, @quest])
  end

  # Takes `count` of `item_id` out of the bags behind the zone's back (no items_changed).
  defp take_from_bags(character_id, item_id, count) do
    model = Inventory.load(character_id)
    {:ok, _} = model |> Inventory.remove_count(item_id, count, :quest) |> Inventory.commit()
  end

  defp quest_state(character_id), do: get_in(MemoryStore.dump(character_id), [:quests, @quest, :state])

  test "a quest taken without its supplied item gets it once the bags have room, and at a zone change", %{
    character: character,
    zone: zone,
    guid: guid
  } do
    # The state the 2026-10-17 Exile spellslinger run left "Fiery Vengeance" in: Accepted with the
    # bags full, so the grenade was never given (the tester command takes the quest without the
    # accept's bag check, as accepts did before it).
    fill_bags(character.id)
    assert {:ok, {:added, @quest, _}} = Instance.quest_command(zone, guid, {:add, @quest})
    wait_until(fn -> quest_state(character.id) == 1 end)
    assert item_count(character.id, @item) == 0

    # A bag change while the bags are still full gives nothing and says nothing.
    Process.sleep(200)
    flush_sent()
    Instance.items_changed(zone, guid, :all)
    Process.sleep(300)
    assert item_count(character.id, @item) == 0
    refute_received {:sent, :server_item_error, _}

    # A slot freed (an item sold or destroyed): the grenade arrives.
    take_from_bags(character.id, @filler, 1)
    Instance.items_changed(zone, guid, :all)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert item_count(character.id, @item) == 1

    # Only one, however often the bags change.
    Instance.items_changed(zone, guid, :all)
    Process.sleep(300)
    assert item_count(character.id, @item) == 1

    # Gone without a bag message (a log loaded without it): the next zone change gives it again.
    take_from_bags(character.id, @item, 1)
    assert item_count(character.id, @item) == 0
    Instance.zone_entered(zone, guid, 455)
    wait_until(fn -> item_count(character.id, @item) == 1 end)
    assert item_count(character.id, @item) == 1

    # Abandoned, the quest takes it back and nothing gives it again.
    Instance.quest_abandon(zone, guid, @quest)
    wait_until(fn -> item_count(character.id, @item) == 0 end)
    Instance.items_changed(zone, guid, :all)
    Instance.zone_entered(zone, guid, 455)
    Process.sleep(300)
    assert item_count(character.id, @item) == 0
  end

  defp flush_sent do
    receive do
      {:sent, _, _} -> flush_sent()
    after
      0 -> :ok
    end
  end

  test "every item the Exile day-one runs found missing is one the accept supplies" do
    # The quest_item_missing blockers of the Exile runs (2026-10-17 to 2026-10-23): none of these
    # quests pushes an item (Quest2 pushed_itemId*), no creature drops one, and each item is a
    # quest-gated clicky the accept supplies, so a quest left without it was one accepted with the
    # bags full, which `items_changed/2` and a zone change now mend.
    for {quest, items} <- [
          {4951, [12_635]},
          {3769, [6938, 12_639]},
          {4771, [12_452]},
          {4743, [12_444]},
          {4982, [12_689]},
          {4944, [12_573]}
        ] do
      {:ok, info} = Info.get(quest)
      assert Info.pushed_items(info) == [], "quest #{quest} pushes an item"
      assert Info.activation_items(info) == items, "quest #{quest}"
    end
  end

  test "an item the quest pushes or a CollectItem objective asks for is not supplied" do
    # Pushed on accept by quest 2018: never supplied.
    assert BezgelorData.Store.quest_activation_items(2018) == []
    # A CollectItem objective's item (6252 for quest 3252): never supplied either.
    assert BezgelorData.Store.quest_activation_items(3252) == []
  end
end

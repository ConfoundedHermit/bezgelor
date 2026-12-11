defmodule BezgelorWorld.Quest.CommunicatorCallsTest do
  @moduledoc """
  The communicator calls of the 2026-10-14 client finding (character "Tester",
  Exile Warrior level 14 in Thayd): ClientCommunicatorAction packets that
  arrive before ClientEnteredWorld (`EarlyCalls`), a server-started call that
  rang again at every ClientZoneChange (2099 "Professor Earp", delivering
  4985), and answering a missed call (a Mentioned quest) without a quest giver
  (10457, "Crafting for the Exiles in Thayd", delivered by call 7906).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{ClientActivation, Communicator, EarlyCalls, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  # The tester's id lies far above any database character's: the calls save quest state under it in the shared test
  # quest store, and a low id (1, 4) is a real test character's in a fresh database (quest_command_handler_test).
  @character_id 7_000_001

  @exile 167
  # World 51 (the Exile continent); WorldZone 1088 is inside 993 inside 29, the
  # WorldZone call 2099 is tied to.
  @world 51

  defp tester_info(overrides \\ %{}) do
    character = %{id: @character_id, level: 14, race: 1, class: 1, faction_id: @exile}
    Map.merge(%{character: character, quests: QuestLog.new()}, overrides)
  end

  defp calls(out) do
    for {:player, opcode, data} <- out, opcode == :server_communicator_message do
      {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)
      {:ok, check, _} = BezgelorProtocol.PacketReader.read_bit(r)
      {id, check}
    end
  end

  describe "EarlyCalls" do
    test "records actions, the last one per quest wins" do
      pending =
        []
        |> EarlyCalls.record(9083, true)
        |> EarlyCalls.record(9160, true)
        |> EarlyCalls.record(9083, false)

      assert pending == [{9160, true}, {9083, false}]
    end

    test "is bounded" do
      pending = Enum.reduce(1..100, [], &EarlyCalls.record(&2, &1, true))
      assert length(pending) == 32
      assert List.last(pending) == {100, true}
    end

    test "applies Mentioned and withdrawn offers to the loaded log" do
      log = QuestLog.new([%{id: 3480, state: 5}])

      {log, events} = EarlyCalls.apply_to(log, [{3667, true}, {3480, false}])

      assert QuestLog.quest_state(log, 3667) == 5
      assert QuestLog.quest_state(log, 3480) == nil
      assert [{:send, %{quest_id: 3667, state: 5}}, {:save, %{id: 3667, state: 5}}, {:delete, 3480}] = events
    end

    test "leaves a quest the player already has alone, and skips an unknown quest" do
      log = QuestLog.new([%{id: 3480, state: 1, flags: 2, objectives: [0, 0]}])
      {log, events} = EarlyCalls.apply_to(log, [{3480, true}, {32_000, true}])

      assert QuestLog.quest_state(log, 3480) == 1
      assert events == []
    end

    test "the Mentioned quests are in the ServerQuestInit" do
      {log, _} = EarlyCalls.apply_to(QuestLog.new(), [{3480, true}])
      assert %{inactive: [%{quest_id: 3480, state: 5}], active: [], completed: []} = QuestLog.init_packet(log)
    end
  end

  describe "server-started calls" do
    test "call 2099 (delivering 4985) rings once per stay, not at every zone change" do
      info = tester_info()

      {info, out} = PlayerQuests.zone_entered(info, @world, 1088)
      assert {2099, 1} in calls(out)

      {info, out} = PlayerQuests.zone_entered(info, @world, 1089)
      refute Enum.any?(calls(out), &match?({2099, _}, &1))

      {_info, out} = PlayerQuests.zone_entered(info, @world, 1088)
      assert calls(out) == []

      # A new stay (another zone instance, a new login) rings it again.
      {_info, out} = PlayerQuests.zone_entered(tester_info(), @world, 1088)
      assert {2099, 1} in calls(out)
    end

    test "a call whose quest is Mentioned does not ring" do
      info = tester_info(%{quests: QuestLog.new([%{id: 4985, state: 5}])})
      {_info, out} = PlayerQuests.zone_entered(info, @world, 1088)
      refute Enum.any?(calls(out), &match?({2099, _}, &1))
    end

    test "the packet is ServerCommunicatorMessage with CheckConditions" do
      {_info, out} = PlayerQuests.zone_entered(tester_info(), @world, 1088)
      assert Enum.any?(out, &match?({:player, :server_communicator_message, _}, &1))
    end
  end

  describe "calls that wait on a quest in progress (Levian Bay, call 2624 delivering 5960)" do
    @dominion 166
    # 5959's chain, done.
    @before_5959 [5855, 5856, 5857, 5868, 6789, 5859, 5860]

    defp dominion_info(quests) do
      character = %{id: @character_id + 3, level: 6, race: 1, class: 1, faction_id: @dominion}
      %{character: character, quests: QuestLog.new(quests)}
    end

    defp done(ids), do: for(id <- ids, do: %{id: id, state: 3})

    defp row(id), do: Enum.find(BezgelorData.Store.list(:communicator_messages), &(&1.id == id))

    test "the quest condition is the client's (0x14043d870), not a QuestState" do
      in_progress = QuestLog.new([%{id: 5959, state: 1, objectives: [1, 0, 0, 0]}])
      untouched = QuestLog.new([%{id: 5959, state: 1, objectives: [0, 0, 0, 0]}])
      completed = QuestLog.new(done([5959]))

      # 5: objective 0 complete, 14: objective 0 not complete; only while the quest is in progress.
      assert Communicator.quest_condition?(in_progress, 5959, 5)
      refute Communicator.quest_condition?(untouched, 5959, 5)
      refute Communicator.quest_condition?(completed, 5959, 5)
      assert Communicator.quest_condition?(untouched, 5959, 14)
      refute Communicator.quest_condition?(completed, 5959, 14)
      # 12: Accepted or Achieved; 13: Achieved or Completed; 11: can be taken.
      assert Communicator.quest_condition?(untouched, 5959, 12)
      refute Communicator.quest_condition?(completed, 5959, 12)
      assert Communicator.quest_condition?(completed, 5959, 13)
      assert Communicator.quest_condition?(QuestLog.new(), 5959, 11)
      refute Communicator.quest_condition?(completed, 5959, 11)
      # Otherwise the state itself; Mentioned reads as 0 (not in the log).
      assert Communicator.quest_condition?(completed, 5959, 3)
      assert Communicator.quest_condition?(QuestLog.new([%{id: 5959, state: 5}]), 5959, 0)
      assert Communicator.quest_condition?(completed, 0, 7)
    end

    test "2624 meets the player only while objective 0 of 5959 is done and 5959 not turned in" do
      m = row(2624)
      assert %{quest00: 5959, state00: 5, questIdDelivered: 5960} = m
      player = fn log -> %{level: 6, race: 1, class: 1, faction: @dominion, log: log, meets_prerequisite: fn _ -> true end} end

      assert Communicator.meets?(m, player.(QuestLog.new(done(@before_5959) ++ [%{id: 5959, state: 2, objectives: [1, 1, 1, 1]}])))
      refute Communicator.meets?(m, player.(QuestLog.new(done(@before_5959 ++ [5959]))))
    end

    test "a 5959 completed without its steps would have rung 2624: prep mentions 5960" do
      info = dominion_info(done(@before_5959 ++ [5959]))

      {info, out, mentioned} = PlayerQuests.mention_missed_calls(info, 5959)
      assert mentioned == [5960]
      assert QuestLog.quest_state(info.quests, 5960) == 5
      assert Enum.any?(out, &match?({:player, :server_quest_state_change, _}, &1))

      # The ServerQuestInit of a relog carries it (inactive, Mentioned).
      assert %{quest_id: 5960, state: 5} in QuestLog.init_packet(info.quests).inactive

      # Once Mentioned (or in the log at all) there is nothing more to hear.
      assert {_, [], []} = PlayerQuests.mention_missed_calls(info, 5959)
    end

    test "a player who does not meet the delivered quest's conditions hears nothing" do
      # An Exile character: 5960 is Dominion only, so call 2624 would not have offered it.
      info = %{dominion_info(done(@before_5959 ++ [5959])) | character: %{id: @character_id, level: 6, race: 1, class: 1, faction_id: @exile}}
      assert {_, [], []} = PlayerQuests.mention_missed_calls(info, 5959)
    end

    test "the giver offers a flag-0x400 quest only once it is Mentioned (ClientActivation)" do
      quests = Map.new(@before_5959 ++ [5959], &{&1, {3, []}})
      refute {:new, 5960} in ClientActivation.dialog(26_071, quests)
      assert {:new, 5960} in ClientActivation.dialog(26_071, Map.put(quests, 5960, {5, []}))
      # 5861 has no flag 0x400: its giver offers it once 5959 is done.
      assert {:new, 5861} in ClientActivation.dialog(26_071, quests)
    end
  end

  describe "flag-0x400 quests that no call delivers (docs/research/2026-10-10-quest-objectives.md)" do
    # {quest, its Creature2 giver, its prerequisite quests}. 8944 "Ability Training 101" (Northern
    # Wilds) was delivered by a call our client's CommunicatorMessages lacks (the server rings a
    # designed one, see below); 7016, 3618 and 3664 have no text in the client and look cut. Nothing in
    # the client but a call, ServerQuestStateChange or ServerQuestInit makes a quest Mentioned.
    @undelivered [
      {8944, 54_658, []},
      {7016, 24_627, []},
      {3618, 11_921, [3617]},
      {3664, 11_921, [3504]}
    ]

    test "each carries flag 0x400 and has a giver, and no CommunicatorMessages row delivers it" do
      for {quest, giver, _} <- @undelivered do
        assert {:ok, info} = BezgelorWorld.Quest.Info.get(quest)
        assert BezgelorWorld.Quest.Info.needs_mention?(info), "#{quest}"
        assert quest in BezgelorWorld.Quest.Relations.given_by(giver), "#{quest}"
        refute Communicator.delivered?(quest), "#{quest}"
      end
    end

    test "their giver offers nothing until something makes them inactive (ClientActivation)" do
      for {quest, giver, before} <- @undelivered do
        quests = Map.new(before, &{&1, {3, []}})
        refute {:new, quest} in ClientActivation.dialog(giver, quests), "#{quest}"
        mentioned = Map.put(quests, quest, {5, []})
        assert {:new, quest} in ClientActivation.dialog(giver, mentioned), "#{quest}"
      end
    end

    test "9018, 9034 and 9166, the other three Ability Training 101 quests, each have a call" do
      for quest <- [9018, 9034, 9166], do: assert(Communicator.delivered?(quest), "#{quest}")
    end
  end

  describe "designed calls (designed_calls.json: 8944 Ability Training 101, a guess)" do
    @northern_wilds 35
    @dominion_faction 166
    # The M.A.C. at Settler's Reach: giver and receiver of 8944.
    @mac 54_658

    defp wilds_info(level, overrides \\ %{}) do
      character = %{id: 7, level: level, race: 1, class: 1, faction_id: @exile}
      Map.merge(%{character: character, quests: QuestLog.new()}, overrides)
    end

    defp state_changes(out), do: for({:player, :server_quest_state_change, _} = p <- out, do: p)

    # The (quest, state) the packets carry (quest id 15 bits, state uint32).
    defp states(out) do
      for {:player, :server_quest_state_change, data} <- out do
        alias BezgelorProtocol.PacketReader
        {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, state, _} = PacketReader.read_uint32(r)
        {quest_id, state}
      end
    end

    # The client cannot offer 8944 (Prerequisite 6232, "Level < 1", on the quest and its M.A.C.), so the
    # call starts it: Accepted, and Achieved at once as it has no objectives.
    test "an Exile at level 4 entering Northern Wilds hears it: 8944 is started, not Mentioned" do
      {info, out} = PlayerQuests.zone_entered(wilds_info(4), @world, @northern_wilds)

      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
      assert {8944, 1} in states(out)
      assert {8944, 5} not in states(out)
    end

    test "the call started once rings once, whatever the client sends about it" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(5), @world, @northern_wilds)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)

      assert {_, out} = PlayerQuests.designed_calls(info)
      assert state_changes(out) == []

      # ClientCommunicatorAction for it, withdrawn or engaged: nothing changes, nothing is sent again.
      for engaged <- [false, true, false] do
        {after_action, out} = PlayerQuests.communicator_action(info, 8944, engaged)
        assert states(out) == []
        assert QuestLog.quest_state(after_action.quests, 8944) == QuestLog.state(:achieved)
      end
    end

    test "it rings when the level rises or a quest changes, not only on zone entry" do
      {info, out} = PlayerQuests.zone_entered(wilds_info(3), @world, @northern_wilds)
      assert state_changes(out) == []
      assert QuestLog.quest_state(info.quests, 8944) == nil

      info = put_in(info.character.level, 4)
      {info, out} = PlayerQuests.designed_calls(info)
      assert {8944, 1} in states(out)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
    end

    test "a Mentioned 8944 from before (stored by an earlier build) is started too" do
      old = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 5}])})
      {info, out} = PlayerQuests.designed_calls(Map.put(old, :world_zone_id, @northern_wilds))
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
      assert {8944, 1} in states(out)
    end

    test "it does not ring elsewhere, for a character who has the quest, or for a Dominion one" do
      {_, out} = PlayerQuests.zone_entered(wilds_info(4), @world, 1088)
      assert state_changes(out) == []

      has = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 1, objectives: [0]}])})
      {info, out} = PlayerQuests.designed_calls(Map.put(has, :world_zone_id, @northern_wilds))
      assert out == []
      assert QuestLog.quest_state(info.quests, 8944) == 1

      done = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 3}])})
      assert {_, []} = PlayerQuests.designed_calls(Map.put(done, :world_zone_id, @northern_wilds))

      hidden = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 7}])})
      assert {_, []} = PlayerQuests.designed_calls(Map.put(hidden, :world_zone_id, @northern_wilds))

      dominion = put_in(wilds_info(4).character.faction_id, @dominion_faction)
      {info, out} = PlayerQuests.zone_entered(dominion, @world, @northern_wilds)
      assert state_changes(out) == []
      assert QuestLog.quest_state(info.quests, 8944) == nil
    end

    # The M.A.C.'s own dialog for 8944 is the client's (a Trainer, interaction type 0x2A, while the quest
    # carries the unmeetable Prerequisite 6232), so talking to it hands the quest in from the server's side.
    test "talking to the M.A.C. hands in the started quest" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(4), @world, @northern_wilds)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)

      {info, out} = PlayerQuests.interacted(info, @mac)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:completed)
      assert {8944, 3} in states(out)
    end

    test "talking to someone else does not hand it in" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(4), @world, @northern_wilds)
      {info, out} = PlayerQuests.interacted(info, 54_652)
      assert QuestLog.quest_state(info.quests, 8944) == QuestLog.state(:achieved)
      assert states(out) == []
    end
  end

  describe "ignoring a call (ClientQuestSetIgnore: the red X in Recent Calls)" do
    test "ClientQuestSetIgnore has a handler" do
      registrations = BezgelorWorld.HandlerRegistration.registrations()
      assert {:client_quest_set_ignore, BezgelorWorld.Handler.QuestHandler.SetIgnore} in registrations
    end

    test "8944 Ability Training 101: ignored, it leaves Recent Calls and the call does not start it" do
      {info, _} = PlayerQuests.zone_entered(wilds_info(3), @world, @northern_wilds)
      {info, out} = PlayerQuests.set_ignored(info, 8944, true)
      assert [_] = state_changes(out)
      assert QuestLog.quest_state(info.quests, 8944) == 7

      # Not started: not on a quest change, nor at the next zone entry, nor after a relog.
      info = put_in(info.character.level, 4)
      assert {info, []} = PlayerQuests.designed_calls(info)
      {info, out} = PlayerQuests.zone_entered(info, @world, @northern_wilds)
      assert state_changes(out) == []
      assert %{quest_id: 8944, state: 7} in QuestLog.init_packet(info.quests).inactive

      # Unignore from the quest log: Mentioned again, and the next check starts it.
      {info, _} = PlayerQuests.set_ignored(info, 8944, false)
      assert QuestLog.quest_state(info.quests, 8944) == 5
      {info, out} = PlayerQuests.designed_calls(info)
      assert {8944, 1} in states(out)
      assert QuestLog.quest_state(info.quests, 8944) == 2
    end
  end

  describe "answering a missed call (a Mentioned quest)" do
    test "10457 is delivered by call 7906 and accepted from the call, without a quest giver" do
      assert Communicator.delivered?(10_457)

      ctx = %{
        visible_creatures: MapSet.new(),
        level: 14,
        race: 1,
        class: 1,
        faction: @exile,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: ~U[2026-10-14 22:00:00Z]
      }

      log = QuestLog.new([%{id: 10_457, state: 5}])
      assert {:ok, log, _events} = QuestLog.accept(log, 10_457, ctx)
      # It has no objectives (the crafting ones come from the tradeskill), so it
      # is Achieved at once and waits for its receiver.
      assert QuestLog.quest_state(log, 10_457) == 2
    end

    # 8944 "Ability Training 101" (Exile, Northern Wilds) is rung by the designed call 8944. Its own
    # Prerequisite is 6232, "Level < 1" (prerequisites.json), which no character meets, so the accept
    # was refused with :prerequisites after the player had answered the call (issue #986).
    test "8944 is accepted from its missed call (its designed record replaces the unmeetable Prerequisite)" do
      info = wilds_info(4, %{quests: QuestLog.new([%{id: 8944, state: 5}])})
      assert QuestLog.quest_state(info.quests, 8944) == 5

      {info, _out} = PlayerQuests.accept(info, 8944, 300, %{visible_creatures: [], unit: %{}})
      assert QuestLog.quest_state(info.quests, 8944) in [1, 2]
    end

    # A client can send ClientCommunicatorAction for any quest, so a Mentioned state proves nothing
    # about the quest's own gates: the accept still reads its Prerequisite.
    test "a spoofed communicator action for a quest with an unmet Prerequisite does not unlock its accept" do
      # 3667 has Prerequisite 3560 (a quest state) and no call delivers it.
      refute BezgelorWorld.Quest.Communicator.delivered?(3667)
      log = QuestLog.mention(QuestLog.new(), 3667) |> elem(1)
      assert QuestLog.quest_state(log, 3667) == 5

      ctx = %{
        visible_creatures: MapSet.new(),
        level: 4,
        race: 1,
        class: 1,
        faction: @exile,
        meets_prerequisite: fn _ -> false end,
        item: nil,
        now: ~U[2026-12-10 12:00:00Z]
      }

      assert {:error, :prerequisites} = QuestLog.accept(log, 3667, ctx)
    end

    # 4939 is delivered by a call and carries a path and achievement Prerequisite (5962): answering
    # its call still needs that Prerequisite met.
    test "a call quest with a real path or achievement Prerequisite stays blocked while it is unmet" do
      assert BezgelorWorld.Quest.Communicator.delivered?(4939)
      log = QuestLog.new([%{id: 4939, state: 5}])

      ctx = %{
        visible_creatures: MapSet.new(),
        level: 4,
        race: 1,
        class: 1,
        faction: @exile,
        item: nil,
        now: ~U[2026-12-10 12:00:00Z]
      }

      assert {:error, :prerequisites} =
               QuestLog.accept(log, 4939, Map.put(ctx, :meets_prerequisite, fn _ -> false end))

      assert {:ok, _log, _events} =
               QuestLog.accept(log, 4939, Map.put(ctx, :meets_prerequisite, fn _ -> true end))
    end
  end
end

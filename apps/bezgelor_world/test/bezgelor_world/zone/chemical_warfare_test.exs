defmodule BezgelorWorld.Zone.ChemicalWarfareTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.Instance

  @quest 4745
  @canister 17_414
  @spray 22_259
  @at {5086.5, -908.5, -2021.6}

  setup do
    id = 73_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "closing a canister stops only its own spray, for the player who closed it", %{
    id: id,
    zone: zone
  } do
    save_quest(id, :accepted)
    conn = connection()
    other_conn = connection()
    guid = enter_at_ranch(zone, conn, id)
    other = enter_at_ranch(zone, other_conn, id + 1)

    # Captured Galeras canister and spray #2 are at the reported position.
    canister = ranch_unit(zone, @canister, 2)
    spray = ranch_unit(zone, @spray, 2)
    next_spray = ranch_unit(zone, @spray, 14)
    refute MapSet.member?(Instance.hidden_units(zone, guid), spray)

    CreatureViewers.add(spray, conn)
    CreatureViewers.add(spray, other_conn)
    Instance.activate_unit(zone, guid, canister, :cast, 1)

    assert eventually(
             fn -> MemoryStore.dump(id).quests[@quest].checklist == %{2 => 0b111} end,
             15_000
           )

    assert MapSet.member?(Instance.hidden_units(zone, guid), spray)
    refute MapSet.member?(Instance.hidden_units(zone, guid), next_spray)
    refute MapSet.member?(Instance.hidden_units(zone, guid), canister)
    refute MapSet.member?(Instance.hidden_units(zone, other), spray)
    assert CreatureViewers.viewers(spray) == [other_conn]

    assert_receive {:sent, :server_entity_destroy, payload, :ok}, 1_000
    assert {:ok, ^spray, _reader} = PacketReader.read_uint32(PacketReader.new(payload))
  end

  test "zone entry restores spray visibility from the saved quest checklist and state", %{
    id: id,
    zone: zone
  } do
    closed = ranch_unit(zone, @spray, 0)
    open = ranch_unit(zone, @spray, 2)
    conn = connection()

    for state <- [:accepted, :achieved, :completed] do
      save_quest(id, state)
      guid = enter_at_ranch(zone, conn, id)
      hidden = Instance.hidden_units(zone, guid)

      assert MapSet.member?(hidden, closed)
      assert MapSet.member?(hidden, open) == (state != :accepted)
      Instance.leave(zone, guid)
    end
  end

  defp save_quest(id, state) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(state),
      flags: 2,
      objectives: [2, 1, 2],
      checklist: %{2 => 0b11},
      reset: nil
    })
  end

  defp enter_at_ranch(zone, connection, id) do
    enter(zone, connection,
      id: id,
      position: @at,
      character: [level: 16, class: 7],
      health: 10_000
    )
  end

  defp ranch_unit(zone, creature, index) do
    [unit] =
      Enum.filter(
        creatures_of(zone, creature, @at, 60.0),
        &(&1.spawn_def.quest_checklist_idx == index)
      )

    unit.entity.guid
  end
end

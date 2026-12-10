defmodule BezgelorWorld.Zone.SpecPersistenceTest do
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{ActionSets, Inventory, Repo}
  alias BezgelorProtocol.PacketReader

  alias BezgelorProtocol.Packets.World.{
    ClientCommitAmpSpec,
    ClientRequestActionSetChanges,
    ClientRespecAmps
  }

  alias BezgelorWorld.{Portal, TestHelpers, WorldManager}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @credits 10_000
  @relentless 18309
  @reserves 18585
  @crit_amp 23
  @crit_spell 56845
  @single_price 150

  setup tags do
    settings =
      for {key, value} <- [ability_store: :db, innate_passives: true] do
        previous = Application.fetch_env(:bezgelor_world, key)
        Application.put_env(:bezgelor_world, key, value)
        {key, previous}
      end

    on_exit(fn ->
      for {key, previous} <- settings do
        case previous do
          {:ok, value} -> Application.put_env(:bezgelor_world, key, value)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    {_, character} = account_with_character(%{level: 15})
    {:ok, _} = Inventory.modify_currency(character.id, :gold, @credits)

    set = %{ActionSets.empty_set() | slots: %{0 => @relentless}, amps: [@crit_amp]}
    saved = %{ActionSets.new_state() | sets: %{0 => set}}
    build = tags[:build]
    if build != :missing, do: :ok = ActionSets.save(character.id, saved)

    world_id = 960_000 + System.unique_integer([:positive])
    zone = {world_id, 1}

    {:ok, pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Build persistence"})

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: character.name,
      level: character.level,
      position: {1000.0, 10.0, 1000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 1000,
      max_health: 1000
    }

    ctx = %{
      account_id: character.account_id,
      character_id: character.id,
      saved: saved,
      zone: zone,
      pid: pid,
      guid: guid
    }

    if build == :read_failure do
      # The zone shares this sandbox. Rename the relation just for its entry read.
      Repo.query!("ALTER TABLE character_action_sets RENAME TO cls01_saved_action_sets")
    end

    :ok = Instance.enter(zone, entity, character, self())

    case build do
      :read_failure ->
        Repo.query!("ALTER TABLE cls01_saved_action_sets RENAME TO character_action_sets")

      :missing ->
        :ok

      nil ->
        TestHelpers.wait_until(fn -> crit_aura(ctx) != nil end)
    end

    {:ok, Map.put(ctx, :before, info(ctx))}
  end

  test "a paid AMP replacement keeps the old build and credits when the set write fails", ctx do
    reject_writes(ctx, "character_action_sets")

    request(ctx, {:commit_amps, %ClientCommitAmpSpec{amps: []}})

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_list, data}}
    assert amps(data) == [@crit_amp]
    assert_unchanged(ctx)
    refute_paid_publication()
  end

  test "a wallet write failure keeps a respec intact, and a retry saves and charges once", ctx do
    reject_writes(ctx, "character_currencies")
    respec = {:respec, %ClientRespecAmps{spec_index: 0, respec_type: 2, value: @crit_amp}}

    request(ctx, respec)

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_list, data}}
    assert amps(data) == [@crit_amp]
    assert_unchanged(ctx)
    refute_paid_publication()

    Repo.query!("DROP TRIGGER cls01_reject_write ON character_currencies")
    request(ctx, respec)

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_respec_result, respec_result}}
    {:ok, 1, reader} = PacketReader.read_bits(PacketReader.new(respec_result), 7)
    {:ok, 0, reader} = PacketReader.read_byte(reader)
    assert {:ok, 1, _} = PacketReader.read_byte(reader)

    assert_receive {:"$gen_cast", {:send_packet, :server_combat_reward, reward}}
    {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(reward), 5)
    # Level 15 single-AMP respec: 137 × 1.1, rounded down.
    expected_credits = @credits - @single_price
    assert {:ok, ^expected_credits, _} = PacketReader.read_uint64(reader)

    assert_receive {:"$gen_cast", {:send_packet, :server_amp_list, data}}
    assert amps(data) == []
    assert_receive {:"$gen_cast", {:send_packet, :server_spell_buff_remove, _}}
    assert crit_aura(ctx) == nil
    assert info(ctx).spells.amps == []
    assert info(ctx).spec.sets[0].amps == []
    assert ActionSets.load(ctx.character_id).sets[0].amps == []
    assert Inventory.get_currency(ctx.character_id, :gold) == expected_credits
    refute_paid_publication()
  end

  test "a free save reports failure and changes nothing until storage recovers", ctx do
    reject_writes(ctx, "character_action_sets")
    changes = change_bar()

    request(ctx, changes)

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert {result, @relentless} = action_set(data)
    assert result != 1
    assert_unchanged(ctx)
    refute_paid_publication()

    Repo.query!("DROP TRIGGER cls01_reject_write ON character_action_sets")
    request(ctx, changes)

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert action_set(data) == {1, @reserves}
    assert ActionSets.load(ctx.character_id).sets[0].slots == %{0 => @reserves}
    assert info(ctx).spec.sets[0].slots == %{0 => @reserves}
    assert crit_aura(ctx) != nil
    assert Inventory.get_currency(ctx.character_id, :gold) == @credits
    refute_paid_publication()
  end

  @tag build: :read_failure
  test "defaults shown after a failed build read cannot overwrite the recovered saved build",
       ctx do
    assert ctx.before.spec.sets[0].amps == []
    assert ActionSets.load(ctx.character_id) == ctx.saved

    request(ctx, change_bar())

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert {result, _slot} = action_set(data)
    assert result != 1
    Instance.spec_grant(ctx.zone, ctx.guid, {:amp_power, 1})
    assert info(ctx).spec == ctx.before.spec
    assert ActionSets.load(ctx.character_id) == ctx.saved
    assert Inventory.get_currency(ctx.character_id, :gold) == @credits
  end

  test "an online admin receives the write error instead of an acknowledged reset", ctx do
    reject_writes(ctx, "character_action_sets")

    assert {:error, :storage_unavailable} =
             Instance.spec_admin(ctx.zone, ctx.guid, {:reset, :amps})

    assert_unchanged(ctx)
    refute_receive {:"$gen_cast", {:send_packet, :server_ability_book, _}}
  end

  test "an online admin edit that times out in the zone queue never writes", ctx do
    register_session(ctx)
    :ok = :sys.suspend(ctx.pid)

    try do
      assert {:error, :zone_unavailable} =
               Portal.ability_command(ctx.character_id, {:reset, :amps})
    after
      :ok = :sys.resume(ctx.pid)
    end

    # A synchronous call from the same sender drains the rejected edit before the assertions.
    Instance.info(ctx.pid)
    assert_unchanged(ctx)
    refute_receive {:"$gen_cast", {:send_packet, :server_ability_book, _}}

    assert :ok = Portal.ability_command(ctx.character_id, {:reset, :amps})
    assert ActionSets.load(ctx.character_id).sets[0].amps == []
    assert info(ctx).spec.sets[0].amps == []
  end

  test "an admin edit already saved can reply successfully after the queue timeout", ctx do
    register_session(ctx)
    tag = make_ref()
    test_pid = self()
    {world_id, _} = ctx.zone

    # This event is emitted in the zone after saving but before replying.
    :ok =
      :telemetry.attach(
        tag,
        [:bezgelor, :ability, :admin],
        &__MODULE__.pause_admin_reply/4,
        {world_id, test_pid, tag}
      )

    on_exit(fn -> :telemetry.detach(tag) end)
    task = Task.async(fn -> Portal.ability_command(ctx.character_id, {:reset, :amps}) end)

    try do
      assert_receive {^tag, :saved}, 2_000
      assert ActionSets.load(ctx.character_id).sets[0].amps == []
      assert Task.yield(task, 10_500) == nil
    after
      send(ctx.pid, {tag, :reply})
    end

    assert Task.await(task) == :ok
    assert info(ctx).spec.sets[0].amps == []
  end

  def pause_admin_reply(_event, _measurements, %{zone_id: world_id}, {world_id, test_pid, tag}) do
    send(test_pid, {tag, :saved})

    receive do
      {^tag, :reply} -> :ok
    after
      15_000 -> :ok
    end
  end

  def pause_admin_reply(_event, _measurements, _meta, _config), do: :ok

  @tag build: :missing
  test "a character with no saved build can save its first one", ctx do
    assert ActionSets.load(ctx.character_id).sets == %{}

    request(ctx, change_bar())

    assert_receive {:"$gen_cast", {:send_packet, :server_action_set, data}}
    assert action_set(data) == {1, @reserves}
    assert ActionSets.load(ctx.character_id).sets[0].slots == %{0 => @reserves}
  end

  defp reject_writes(ctx, table) do
    # Like the mail atomicity tests, use transactional DDL that the sandbox rolls back.
    Repo.query!("""
    CREATE FUNCTION cls01_reject_write() RETURNS trigger AS $$
    BEGIN RAISE EXCEPTION 'injected build persistence failure'; END
    $$ LANGUAGE plpgsql
    """)

    Repo.query!("""
    CREATE TRIGGER cls01_reject_write BEFORE INSERT OR UPDATE ON #{table}
    FOR EACH ROW WHEN (NEW.character_id = #{ctx.character_id})
    EXECUTE FUNCTION cls01_reject_write()
    """)
  end

  defp register_session(ctx) do
    {world_id, instance_id} = ctx.zone
    connection = self()
    :ok = WorldManager.register_session(ctx.account_id, ctx.character_id, nil, connection)
    on_exit(fn -> WorldManager.unregister_session(ctx.account_id, connection) end)
    :ok = WorldManager.set_entity_guid(ctx.account_id, ctx.guid)
    :ok = WorldManager.update_session_zone(ctx.account_id, world_id, instance_id)
  end

  defp change_bar do
    {:changes,
     %ClientRequestActionSetChanges{
       actions: [@reserves],
       action_set_index: 0,
       action_tiers: [],
       amps: []
     }}
  end

  defp request(ctx, request), do: Instance.spec_request(ctx.zone, ctx.guid, request)
  defp info(ctx), do: :sys.get_state(ctx.pid).player_info[ctx.guid]

  defp crit_aura(ctx),
    do: Enum.find(Map.values(Map.get(info(ctx), :auras, %{})), &(&1.spell4_id == @crit_spell))

  defp assert_unchanged(ctx) do
    assert ActionSets.load(ctx.character_id) == ctx.saved
    assert Inventory.get_currency(ctx.character_id, :gold) == @credits
    assert info(ctx).spec == ctx.before.spec
    assert info(ctx).spells == ctx.before.spells
    assert crit_aura(ctx) != nil
  end

  defp refute_paid_publication do
    for opcode <- [:server_amp_respec_result, :server_combat_reward, :server_spell_buff_remove] do
      refute_receive {:"$gen_cast", {:send_packet, ^opcode, _}}, 50
    end
  end

  defp amps(data) do
    {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(data), 3)
    {:ok, count, reader} = PacketReader.read_bits(reader, 7)

    {amps, _} =
      Enum.map_reduce(List.duplicate(nil, count), reader, fn _, r ->
        {:ok, amp, r} = PacketReader.read_uint16(r)
        {amp, r}
      end)

    amps
  end

  defp action_set(data) do
    {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(data), 3)
    {:ok, _, reader} = PacketReader.read_bits(reader, 2)
    {:ok, result, reader} = PacketReader.read_bits(reader, 6)
    {:ok, _, reader} = PacketReader.read_bits(reader, 6)
    {:ok, _, reader} = PacketReader.read_bits(reader, 4)
    {:ok, _, reader} = PacketReader.read_bits(reader, 9)
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, first_slot, _} = PacketReader.read_uint32(reader)
    {result, first_slot}
  end
end

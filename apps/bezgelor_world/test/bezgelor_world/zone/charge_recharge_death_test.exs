defmodule BezgelorWorld.Zone.ChargeRechargeDeathTest do
  @moduledoc """
  An ability charge whose recharge timer fires while the player is dead (`Zone.Instance`
  `handle_info({:spell_recharge, ...})`): the zone keeps retrying until the player is alive and
  then gives the charge, instead of dropping it and leaving the ability a charge short for good.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.Death
  alias BezgelorWorld.Spell.{Caster, Charges}

  # Concentrated Blade (Esper, level 4): Spell4 44641, two charges.
  @concentrated_blade %{base_spell_id: 28756, ability_charge_count: 2}

  setup do
    saved = for key <- [:death_penalty, :death_overrides, :ability_store], do: {key, Application.get_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Application.put_env(:bezgelor_world, :death_penalty, :gentle)
    Application.put_env(:bezgelor_world, :death_overrides, %{countdown_ms: 0})

    on_exit(fn ->
      for {key, value} <- saved,
          do: if(value == nil, do: Application.delete_env(:bezgelor_world, key), else: Application.put_env(:bezgelor_world, key, value))
    end)

    :ok
  end

  defp zone_pid({zone_id, instance_id}), do: GenServer.whereis(Instance.via_tuple(zone_id, instance_id))

  defp charges_left(zone, guid) do
    caster = :sys.get_state(zone_pid(zone)).player_info |> Map.fetch!(guid) |> Map.fetch!(:caster)
    Caster.charges_left(caster, @concentrated_blade)
  end

  test "a late recharge from before a full refill cannot act on the replacement pool" do
    zone = start_zone()
    guid = enter(zone, connection(), character: [level: 4, class: 3])
    pid = zone_pid(zone)
    base = @concentrated_blade.base_spell_id
    {:ok, spell4} = Store.get_spell4_for_tier(base, 1)
    now = System.monotonic_time(:millisecond)

    {charges, old_actions} = Charges.use(%{}, spell4, now - 13_000)

    assert {:schedule_recharge, 12_000, ^base, old_ref} =
             List.keyfind(old_actions, :schedule_recharge, 0)

    {charges, _} = Charges.add(charges, spell4, 1)
    {replacement, new_actions} = Charges.use(charges, spell4, now - 12_000)

    assert {:schedule_recharge, 12_000, ^base, new_ref} =
             List.keyfind(new_actions, :schedule_recharge, 0)

    assert old_ref != new_ref

    state = :sys.replace_state(pid, &put_in(&1.player_info[guid].caster.charges, replacement))
    visit_ref = state.player_info[guid].monitor
    assert charges_left(zone, guid) == 1

    # Simulate a queued or ghost-retried callback arriving after the newer deadline.
    send(pid, {:spell_recharge, guid, base, visit_ref, old_ref})
    assert charges_left(zone, guid) == 1

    send(pid, {:spell_recharge, guid, base, visit_ref, new_ref})
    packet = await_packet(:server_spell_ability_charges)
    assert {:ok, ^base, reader} = PacketReader.read_bits(PacketReader.new(packet), 18)
    assert {:ok, 2, _reader} = PacketReader.read_uint32(reader)
    assert charges_left(zone, guid) == 2
  end

  test "returning to the same instance does not accept a recharge from the previous visit" do
    zone = start_zone()
    guid = enter(zone, connection(), character: [level: 4, class: 3])
    pid = zone_pid(zone)
    base = @concentrated_blade.base_spell_id
    {:ok, spell4} = Store.get_spell4_for_tier(base, 1)
    {charges, _} = Charges.use(%{}, spell4, System.monotonic_time(:millisecond))
    state = :sys.replace_state(pid, &put_in(&1.player_info[guid].caster.charges, charges))
    previous = state.player_info[guid]

    assert {:ok, entity, spell_state, _} = Instance.transfer_out(zone, guid, :with_spec)

    assert :ok =
             Instance.enter(zone, entity, previous.character, previous.connection, %{}, make_ref(), spell_state)

    now = System.monotonic_time(:millisecond)
    state = :sys.replace_state(pid, &put_in(&1.player_info[guid].caster.charges[base].due_at, now))
    current = state.player_info[guid]
    old_ref = previous.caster.charges[base].recharge_ref
    new_ref = current.caster.charges[base].recharge_ref
    assert current.monitor != previous.monitor
    assert new_ref != old_ref

    send(pid, {:spell_recharge, guid, base, previous.monitor, old_ref})
    assert charges_left(zone, guid) == 1

    send(pid, {:spell_recharge, guid, base, current.monitor, new_ref})
    assert charges_left(zone, guid) == 2
  end

  test "a charge that comes back while the player is dead is given once they are alive again" do
    zone = start_zone()
    Wallet.set_memory(7_701, 1_000)
    guid = enter(zone, connection(), character: [level: 4, class: 3])
    collect_packets(200)

    Instance.cast_spell(zone, guid, %{spell4_base_id: @concentrated_blade.base_spell_id, target_id: 0})
    await_packet(:server_spell_ability_charges)
    assert charges_left(zone, guid) == 1

    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    collect_packets(200)

    # The recharge timer fires while the player is dead: no charge yet.
    pid = zone_pid(zone)
    base = @concentrated_blade.base_spell_id

    state =
      :sys.replace_state(pid, fn state ->
        put_in(state.player_info[guid].caster.charges[base].due_at, System.monotonic_time(:millisecond))
      end)

    info = state.player_info[guid]
    recharge_ref = info.caster.charges[base].recharge_ref
    send(pid, {:spell_recharge, guid, base, info.monitor, recharge_ref})
    collect_packets(200)
    assert charges_left(zone, guid) == 1

    Instance.resurrect(zone, guid, Death.flag(:wake_here))
    await_packet(:server_entity_death_state)

    # Within the retry interval of being alive, the charge is back and the client is told.
    await_packet(:server_spell_ability_charges, 2_500)
    assert charges_left(zone, guid) == 2
  end
end

defmodule BezgelorWorld.Zone.ChargeRechargeDeathTest do
  @moduledoc """
  An ability charge whose recharge timer fires while the player is dead (`Zone.Instance`
  `handle_info({:spell_recharge, ...})`): the zone keeps retrying until the player is alive and
  then gives the charge, instead of dropping it and leaving the ability a charge short for good.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.Death
  alias BezgelorWorld.Spell.Caster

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

    send(pid, {:spell_recharge, guid, base, state.player_info[guid].monitor})
    collect_packets(200)
    assert charges_left(zone, guid) == 1

    Instance.resurrect(zone, guid, Death.flag(:wake_here))
    await_packet(:server_entity_death_state)

    # Within the retry interval of being alive, the charge is back and the client is told.
    await_packet(:server_spell_ability_charges, 2_500)
    assert charges_left(zone, guid) == 2
  end
end

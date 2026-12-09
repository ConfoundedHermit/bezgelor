defmodule BezgelorWorld.Spell.NanoFieldCostZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.AmpWire
  alias BezgelorWorld.Spell.{Auras, Vital}
  alias BezgelorWorld.Zone.Instance

  @character_id 77_389
  @nano_field 23_523
  @base_first 39_180
  @base_second 39_188
  @tier4_first 60_243
  @tier4_second 60_259
  @free_cost 73_025
  @press_lockout 76_043
  @suit_power 8

  setup do
    {zone, _} = start_zone()
    base = %{ActionSets.empty_set() | slots: %{0 => @nano_field}}

    :ok =
      Persistence.save(@character_id, %{ActionSets.new_state() | sets: %{0 => base, 1 => base}})

    on_exit(fn -> Persistence.reset(@character_id) end)
    guid = enter_player(zone, @character_id, class: 5, level: 50)
    {:ok, zone: zone, guid: guid}
  end

  test "Tier 4 waives only the timely second press and switching to the base set restores both costs",
       %{zone: zone, guid: guid} do
    assert_base_costs(zone, guid)

    buy_tier4(zone, guid)
    wait_for_press(zone, guid)
    reset_power(zone, guid, 39)
    press(zone, guid, @tier4_first)
    assert eventually(fn -> player_info(zone, guid).vitals[@suit_power] == 19 end)
    assert {_, %{duration: 2_000}} = eventually(fn -> free_cost_aura(player_info(zone, guid)) end)

    wait_for_press(zone, guid)
    press(zone, guid, @tier4_second)
    assert eventually(fn -> is_nil(free_cost_aura(player_info(zone, guid))) end)
    assert player_info(zone, guid).vitals[@suit_power] == 19

    :ok = Instance.spec_request(zone, guid, {:set_spec, 1})
    assert Loadout.tier(player_info(zone, guid).spec, @nano_field) == 1
    assert_base_costs(zone, guid)
  end

  test "a stale stored free-cost aura cannot waive a late second press", %{zone: zone, guid: guid} do
    buy_tier4(zone, guid)
    reset_power(zone, guid, 39)
    press(zone, guid, @tier4_first)
    {key, _} = eventually(fn -> free_cost_aura(player_info(zone, guid)) end)
    wait_for_press(zone, guid)

    request = %{spell4_base_id: @nano_field, client_cast_id: 19}

    state =
      :sys.replace_state(via(zone), fn state ->
        state =
          put_in(
            state.player_info[guid].auras[key].expires_at,
            System.monotonic_time(:millisecond) - 1
          )

        {:noreply, state} = Instance.handle_cast({:cast_spell, guid, request}, state)
        state
      end)

    assert state.player_info[guid].auras[key].spell4_id == @free_cost
    assert_receive {:sent, @character_id, :server_spell_cast_result, payload}, 1_000
    assert {:ok, 19, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, @tier4_second, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0x35, _reader} = PacketReader.read_bits(reader, 9)

    reset_power(zone, guid, 20)
    press(zone, guid, @tier4_second)
    assert eventually(fn -> player_info(zone, guid).vitals[@suit_power] == 0 end)
  end

  defp buy_tier4(zone, guid) do
    :ok =
      Instance.spec_request(
        zone,
        guid,
        {:changes,
         %ClientRequestActionSetChanges{
           action_set_index: 0,
           actions: [@nano_field],
           action_tiers: [{@nano_field, 5}],
           amps: []
         }}
      )

    assert Loadout.tier(player_info(zone, guid).spec, @nano_field) == 5
  end

  defp assert_base_costs(zone, guid) do
    wait_for_press(zone, guid)
    reset_power(zone, guid, 40)
    press(zone, guid, @base_first)
    assert eventually(fn -> player_info(zone, guid).vitals[@suit_power] == 20 end)
    wait_for_press(zone, guid)
    press(zone, guid, @base_second)
    assert eventually(fn -> player_info(zone, guid).vitals[@suit_power] == 0 end)
  end

  defp press(zone, guid, spell4) do
    cast(zone, guid, @nano_field)
    await_start(spell4)
  end

  defp await_start(spell4) do
    assert_receive {:sent, @character_id, :server_spell_start, packet}, 1_000
    if AmpWire.start_spell(packet) != spell4, do: await_start(spell4)
  end

  defp wait_for_press(zone, guid) do
    assert eventually(fn ->
             info = player_info(zone, guid)
             now = System.monotonic_time(:millisecond)

             Enum.all?([@base_first, @tier4_first], fn root ->
               deadline = info.caster.cooldowns[root]
               deadline == nil or deadline <= now
             end) and
               Enum.all?(Map.get(info, :auras, %{}), fn {_, aura} ->
                 aura.spell4_id != @press_lockout or Auras.expired?(aura, now)
               end)
           end)
  end

  defp reset_power(zone, guid, value) do
    :sys.replace_state(via(zone), fn state ->
      state
      |> put_in([:player_info, guid, :vitals, @suit_power], value)
      |> put_in([:player_info, guid, :properties, Vital.regen_property(@suit_power)], 0.0)
    end)
  end

  defp free_cost_aura(info),
    do: Enum.find(Map.get(info, :auras, %{}), fn {_, aura} -> aura.spell4_id == @free_cost end)

  defp player_info(zone, guid), do: zone_state(zone).player_info[guid]
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end

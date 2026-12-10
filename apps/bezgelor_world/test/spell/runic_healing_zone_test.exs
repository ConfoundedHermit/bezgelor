defmodule BezgelorWorld.Spell.RunicHealingZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Zone.{BoardTrail, Instance}

  @character_id 77_393
  @runic_healing 23_012
  @base_spell 38_507
  @tier_eight_spell 49_584
  @on_start 69_704

  setup do
    previous = Application.fetch_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, true)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :innate_passives, value)
        :error -> Application.delete_env(:bezgelor_world, :innate_passives)
      end
    end)
  end

  test "only the bought Tier 8 set discounts Focus when the player stops moving" do
    {zone, _} = start_zone()
    base = %{ActionSets.empty_set() | slots: %{0 => @runic_healing}}

    :ok =
      Persistence.save(@character_id, %{ActionSets.new_state() | sets: %{0 => base, 1 => base}})

    on_exit(fn -> Persistence.reset(@character_id) end)

    guid = enter_player(zone, @character_id, class: 7, level: 50)

    assert eventually(fn ->
             Enum.any?(Map.get(info(zone, guid), :auras, %{}), fn {_, aura} ->
               aura.spell4_id == @on_start
             end)
           end)

    assert %{spell4: %{id: @base_spell}, costs: [%{vital: 15, amount: 16}]} = press(zone, guid, 1)

    :ok =
      Instance.spec_request(
        zone,
        guid,
        {:changes,
         %ClientRequestActionSetChanges{
           action_set_index: 0,
           actions: [@runic_healing],
           action_tiers: [{@runic_healing, 9}],
           amps: []
         }}
      )

    assert Loadout.tier(info(zone, guid).spec, @runic_healing) == 9

    {x, y, z} = player(zone, guid).position
    move(zone, guid, {x + 1.0, y, z})
    assert is_integer(info(zone, guid).runic_moved_at)

    assert %{spell4: %{id: @tier_eight_spell}, costs: [%{vital: 15, amount: 16}]} =
             press(zone, guid, 2)

    assert eventually(fn ->
             System.monotonic_time(:millisecond) - info(zone, guid).runic_moved_at >=
               BoardTrail.stop_ms()
           end)

    assert %{spell4: %{id: @tier_eight_spell}, costs: [%{vital: 15, amount: 10}]} =
             press(zone, guid, 3)

    :ok = Instance.spec_request(zone, guid, {:set_spec, 1})
    assert Loadout.tier(info(zone, guid).spec, @runic_healing) == 1
    assert %{spell4: %{id: @base_spell}, costs: [%{vital: 15, amount: 16}]} = press(zone, guid, 4)
  end

  defp press({world, instance}, guid, n) do
    request = %{spell4_base_id: @runic_healing, client_cast_id: n}

    state =
      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        state =
          update_in(state.player_info[guid].caster, fn caster ->
            %{caster | pending: %{}, cooldowns: %{}, shared_cooldowns: %{}, global_cooldowns: %{}}
          end)

        {:noreply, state} = Instance.handle_cast({:cast_spell, guid, request}, state)
        state
      end)

    state.player_info[guid].caster.pending
    |> Map.values()
    |> Enum.find(&(&1.client_cast_id == n))
  end

  defp info(zone, guid), do: zone_state(zone).player_info[guid]
end

defmodule BezgelorWorld.Spell.FlameBurstZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance

  @player_id 1
  @base 30_666
  @spell 46_690
  @readiness 69_706

  test "expired Flame Burst readiness no longer counts before the aura sweep removes it" do
    {{world, instance} = zone, _} = start_zone()
    guid = enter_player(zone, @player_id, class: 7, level: 6)
    target = spawn_creature(world, ahead(player(zone, guid).position, 0.0, 4.0))

    Instance.cast_spell(zone, guid, %{spell4_id: @readiness, user_initiated: false})

    key =
      eventually(fn ->
        zone_state(zone).player_info[guid]
        |> Map.get(:auras, %{})
        |> Enum.find_value(fn {key, aura} ->
          if aura.spell4_id == @readiness and aura.duration == 5_000, do: key
        end)
      end)

    refute Map.has_key?(Instance.spell_state(zone, guid).cooldowns, @spell)
    request = %{spell4_base_id: @base, target_id: target, client_cast_id: 9}

    # Handle the press in the same zone callback that ages the live aura.
    # This puts it between the expiry timestamp and the next cleanup tick.
    state =
      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        state = put_in(state.player_info[guid].spells.action_set, [@base])
        expired = System.monotonic_time(:millisecond) - 1
        state = put_in(state.player_info[guid].auras[key].expires_at, expired)
        {:noreply, state} = Instance.handle_cast({:cast_spell, guid, request}, state)
        state
      end)

    assert %{spell4_id: @readiness} = state.player_info[guid].auras[key]
    assert_receive {:sent, @player_id, :server_spell_cast_result, payload}, 1_000
    assert {:ok, 9, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    assert {:ok, @spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, 0x97, _reader} = PacketReader.read_bits(reader, 9)
  end
end

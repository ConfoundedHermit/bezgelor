defmodule BezgelorWorld.Spell.CrowdControlCastZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{Auras, Vital}
  alias BezgelorWorld.Zone.Instance

  @player_id 1
  @mind_over_body 32_820
  @effect_id 1_000_000

  for {name, cc, result, source} <- [{"Stun", 0, 73, 30_436}, {"Knockdown", 8, 158, 58_591}] do
    test "#{name} blocks a cast only until its deadline" do
      {{world, instance} = zone, _} = start_zone()
      guid = enter_player(zone, @player_id, class: 3, level: 6)
      cc = unquote(cc)
      result = unquote(result)
      request = %{spell4_id: @mind_over_body, target_id: guid, client_cast_id: 1}

      # Snapshot both presses in one callback so the aura sweep cannot run between them.
      state =
        :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
          info = state.player_info[guid]

          aura = %{
            effect_unique_id: @effect_id,
            spell4_id: unquote(source),
            caster_guid: guid,
            duration: 5_000,
            cc_state: cc
          }

          {auras, _} =
            Auras.add(Map.get(info, :auras, %{}), aura, System.monotonic_time(:millisecond))

          state = put_in(state.player_info[guid][:auras], auras)

          {:noreply, refused} = Instance.handle_cast({:cast_spell, guid, request}, state)
          assert refused.player_info[guid].caster == info.caster

          assert Vital.value(refused.player_info[guid], Vital.focus()) ==
                   Vital.value(info, Vital.focus())

          expired = System.monotonic_time(:millisecond)
          refused = put_in(refused.player_info[guid].auras[@effect_id].expires_at, expired)
          request = %{request | client_cast_id: 2}
          {:noreply, accepted} = Instance.handle_cast({:cast_spell, guid, request}, refused)
          accepted
        end)

      assert_receive {:sent, @player_id, :server_spell_cast_result, payload}
      assert {:ok, 1, reader} = PacketReader.read_uint32(PacketReader.new(payload))
      assert {:ok, @mind_over_body, reader} = PacketReader.read_bits(reader, 18)
      assert {:ok, ^result, _reader} = PacketReader.read_bits(reader, 9)

      assert %{cc_state: ^cc} = state.player_info[guid].auras[@effect_id]

      assert [%{spell4: %{id: @mind_over_body}}] =
               Map.values(state.player_info[guid].caster.pending)
    end
  end
end

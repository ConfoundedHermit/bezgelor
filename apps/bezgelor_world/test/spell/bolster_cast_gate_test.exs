defmodule BezgelorWorld.Spell.BolsterCastGateTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCastResult
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties}

  # The client labels the paid Tier 8 upgrade as rank 9 in Spell4.
  @bolster 52_142
  @tier_four 52_138
  @request %{spell4_base_id: 19_031, tier: 9, client_cast_id: 1, target_id: 0x2000_0002}

  test "Tier 8 Bolster admits two applications per caster, not one cast with two effects" do
    assert %{prerequisiteIdTargetCast: 43_878} = Store.get_spell4_casting(@bolster)

    esper = player(0x2000_0001, {0.0, 0.0, 0.0})
    ally = player(@request.target_id, {2.0, 0.0, 0.0})

    {caster, auras, landed} = apply_bolster(Caster.new(), esper, ally, %{}, 1_000)
    assert map_size(auras) == 2
    assert Auras.caster_stacks(auras) == %{{@bolster, esper.guid} => 1}
    first_application = auras

    {caster, auras, landed} = apply_bolster(caster, esper, ally, auras, landed + 1_001)
    assert Auras.caster_stacks(auras) == %{{@bolster, esper.guid} => 2}
    assert map_size(auras) == 4
    assert Map.take(auras, Map.keys(first_application)) == first_application

    assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
             Caster.cast(caster, @request, esper, landed + 1_001, world(ally, auras))

    assert payload == rejection()
  end

  test "Tier 4 Bolster frees one slot when the older application expires" do
    esper = player(0x2000_0001, {0.0, 0.0, 0.0})
    ally = player(@request.target_id, {2.0, 0.0, 0.0})
    request = %{@request | tier: 5}
    assert %{prerequisiteIdTargetCast: 43_874} = Store.get_spell4_casting(@tier_four)

    {caster, auras, 0} = apply_bolster(Caster.new(), esper, ally, %{}, 0, request)
    {caster, auras, 3_000} = apply_bolster(caster, esper, ally, auras, 3_000, request)

    assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
             Caster.cast(caster, request, esper, 7_999, world(ally, auras))

    assert payload == rejection(@tier_four)

    {remaining, expired} = Auras.expire(auras, 9_000)
    {_caster, reapplied, 9_000} = apply_bolster(caster, esper, ally, remaining, 9_000, request)
    assert [{:removed, %{expires_at: 8_000}, :expired}] = expired
    assert [%{expires_at: 11_000, next_tick_at: 4_000}] = Map.values(remaining)
    assert Auras.caster_stacks(reapplied) == %{{@tier_four, esper.guid} => 2}
  end

  test "two Espers each get their own two Bolster applications on the same ally" do
    first = player(0x2000_0001, {0.0, 0.0, 0.0})
    second = %{first | guid: 0x2000_0003}
    ally = player(@request.target_id, {2.0, 0.0, 0.0})
    first_key = {@bolster, first.guid}
    second_key = {@bolster, second.guid}

    {first_caster, auras, landed} = apply_bolster(Caster.new(), first, ally, %{}, 1_000)
    first_application = auras

    {second_caster, auras, landed} =
      apply_bolster(Caster.new(), second, ally, auras, landed + 50)

    assert Auras.caster_stacks(auras) == %{first_key => 1, second_key => 1}

    {second_caster, auras, landed} =
      apply_bolster(second_caster, second, ally, auras, landed + 1_001)

    assert Auras.caster_stacks(auras) == %{first_key => 1, second_key => 2}
    assert Map.take(auras, Map.keys(first_application)) == first_application

    {first_caster, auras, landed} = apply_bolster(first_caster, first, ally, auras, landed + 1)
    assert Auras.caster_stacks(auras) == %{first_key => 2, second_key => 2}

    world = world(ally, auras)

    for {caster, esper} <- [{first_caster, first}, {second_caster, second}] do
      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, @request, esper, landed + 1_001, world)

      assert payload == rejection()
    end
  end

  test "the selected foe or no explicit target checks the caster's Bolster applications" do
    esper = player(0x2000_0001, {0.0, 0.0, 0.0})
    foe = %{player(0x4000_0001, {2.0, 0.0, 0.0}) | type: :creature, entity_type: 0, faction: 166}
    ally = player(@request.target_id, {2.0, 0.0, 0.0})
    self_request = %{@request | target_id: esper.guid}

    {caster, auras, landed} = apply_bolster(Caster.new(), esper, esper, %{}, 1_000, self_request)
    esper = with_auras(esper, auras)

    {caster, auras, landed} =
      apply_bolster(caster, esper, esper, auras, landed + 1_001, self_request)

    esper = with_auras(esper, auras)
    assert esper.aura_caster_stacks == %{{@bolster, esper.guid} => 2}
    now = landed + 1_001

    for target_id <- [foe.guid, 0, esper.guid] do
      request = %{@request | target_id: target_id}

      assert {^caster, [{:to_caster, :server_spell_cast_result, payload}]} =
               Caster.cast(caster, request, esper, now, world(foe, %{}))

      assert payload == rejection()
    end

    # A valid ally still receives Bolster even when the caster itself is capped.
    assert {_, [{:to_all, :server_spell_start, _} | _]} =
             Caster.cast(caster, @request, esper, now, world(ally, %{}))
  end

  defp apply_bolster(caster, esper, ally, auras, now, request \\ @request) do
    world = world(ally, auras)
    {caster, actions} = Caster.cast(caster, request, esper, now, world)
    assert [{delay, id}] = for({:schedule, delay, id} <- actions, do: {delay, id})

    landed = now + delay
    {caster, actions} = Caster.execute(caster, id, esper, landed, world)
    effects = for {:apply_aura, guid, aura} <- actions, guid == ally.guid, do: aura

    expected =
      case request.tier do
        5 -> [{123_114, 8_000}]
        9 -> [{123_122, 8_000}, {229_005, 8_000}]
      end

    assert Enum.sort(Enum.map(effects, &{&1.effect_id, &1.duration})) == expected

    auras =
      Enum.reduce(effects, auras, fn aura, acc ->
        {acc, _events} = Auras.add(acc, aura, landed)
        acc
      end)

    {caster, auras, landed}
  end

  defp with_auras(unit, auras), do: Map.put(unit, :aura_caster_stacks, Auras.caster_stacks(auras))

  defp world(ally, auras) do
    unit = with_auras(ally, auras)
    %{unit: fn guid -> if guid == ally.guid, do: unit end}
  end

  defp player(guid, position) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      faction: 167,
      level: 50,
      class: 3,
      health: 300,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(3, 50),
      alive?: true,
      vitals: %{15 => 500},
      auras: []
    }
  end

  defp rejection(spell \\ @bolster) do
    {:ok, writer} =
      ServerSpellCastResult.write(
        %ServerSpellCastResult{
          client_spell_cast_unique_id: @request.client_cast_id,
          spell4_id: spell,
          cast_result: 0x119
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end
end

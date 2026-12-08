defmodule BezgelorWorld.Spell.PersonalDefenseUnitPersistenceTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Zone.PlayerAuras

  @guid 0x2000_0001
  @child 44_521

  for {name, cc} <- [{"Stun", 0}, {"Knockdown", 8}] do
    test "Personal Defense Unit's child stops persisting under #{name}" do
      props = PlayerProperties.base(2, 10)

      unit = %{
        guid: @guid,
        type: :player,
        class: 2,
        alive?: true,
        position: {0.0, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0},
        properties: props,
        cc_states: []
      }

      # Give the real child spell a primary target to isolate persistence from self-proxy routing.
      request = %{spell4_id: @child, target_id: @guid, user_initiated: false}
      {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
      assert {:schedule, delay, cast_id} = Enum.find(actions, &match?({:schedule, _, _}, &1))
      {_caster, actions} = Caster.execute(caster, cast_id, unit, delay)

      auras =
        for {:apply_aura, @guid, %{spell4_id: @child, persistence: [40_551]} = aura} <- actions,
            do: aura

      assert Enum.sort(Enum.map(auras, & &1.modifier.property)) == [159, 160, 161]
      info = %{auras: %{}, vitals: %{}, properties: props, character: %{class: 2}}

      info =
        Enum.reduce(auras, info, fn aura, info ->
          {info, _, _} = PlayerAuras.apply(info, @guid, aura, delay)
          info
        end)

      assert map_size(info.auras) == 3
      assert {^info, [], _} = PlayerAuras.check_persistence(info, @guid, unit)

      {gone, _, changes} =
        PlayerAuras.check_persistence(info, @guid, %{unit | cc_states: [unquote(cc)]})

      assert gone.auras == %{}
      assert length(changes.events) == 3

      assert Enum.all?(
               changes.events,
               &match?({:removed, %{spell4_id: @child}, :persistence}, &1)
             )
    end
  end
end

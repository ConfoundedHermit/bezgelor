defmodule BezgelorProtocol.TransmatCoordinatesTest do
  @moduledoc """
  A taught Transmat Coordinates teleport is an ability item at its fixed Ability slot
  (Thayd, Spell4Base 47768, slot 503; Illium, 47769, slot 504), at login and when a
  Transmat Coordinates item teaches it, whatever order the two were learned in.
  The Recall list (RecallFrame.lua) reads these from the ability book.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Collections
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorProtocol.Packets.World.ServerItemAdd

  # AddSpell rows of Transmat Coordinates 70866 (Thayd) and 70867 (Illium).
  @thayd 70864
  @illium 70865

  setup do
    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  defp item(character, base, slot) do
    AbilityPackets.encode(%ServerItemAdd{
      guid: 0x7000_0000_0000 + character.id * 1_000 + slot,
      item_id: base,
      location: :ability,
      bag_index: slot,
      stack_count: 1,
      durability: 0.0
    })
  end

  test "a taught Illium teleport is an ability item at slot 504 at login", %{character: character} do
    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")

    packets = AbilityPackets.initial_packets(character)

    assert item(character, 47769, 504) in packets
  end

  test "learned Illium then Thayd: each keeps its slot (Illium 504, Thayd 503) at login", %{
    character: character
  } do
    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")
    {:ok, _} = Collections.learn_character_spell(character.id, @thayd, "spell")

    packets = AbilityPackets.initial_packets(character)

    assert item(character, 47769, 504) in packets
    assert item(character, 47768, 503) in packets
  end

  test "learned Illium then Thayd: learning Thayd sends Thayd at 503 and leaves Illium's 504", %{
    character: character
  } do
    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")
    {:ok, _} = Collections.learn_character_spell(character.id, @thayd, "spell")

    packets = AbilityPackets.transmat_unlock_packets(character, @thayd)

    assert item(character, 47768, 503) in packets
    refute item(character, 47769, 504) in packets
    refute item(character, 47768, 504) in packets
  end

  test "a cast from slot 504 is the Illium teleport once it is learned, and nothing before (issue 916)", %{
    character: character
  } do
    session = %{character_id: character.id}

    assert BezgelorProtocol.Handler.CastSpellHandler.ability_at(session, 504) == nil

    {:ok, _} = Collections.learn_character_spell(character.id, @illium, "spell")

    assert BezgelorProtocol.Handler.CastSpellHandler.ability_at(session, 504) == 47769
    assert BezgelorProtocol.Handler.CastSpellHandler.ability_at(session, 503) == nil
  end
end

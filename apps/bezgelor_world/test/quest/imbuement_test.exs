defmodule BezgelorWorld.Quest.ImbuementTest do
  @moduledoc """
  Item imbuements: Xenobite Tooth weapons (12654, ItemImbuement 3) ask for "The Old
  Ultrabot Violence" (9258): destroy creature 12526 while the item is worn. The
  done imbuement is kept on the item and adds RatingCritSeverityIncrease (47).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Inventory, Realms, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.{ItemProperties, Imbuements}
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @item 12654
  @quest 9258
  @ultrabot 12526
  @crit_severity 47

  setup do
    {:ok, account} =
      Accounts.create_account("imbue#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "R", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Imbuer#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1
      })

    character = %{character | level: 8}
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, character: character, info: %{character: character, quests: QuestLog.new()}}
  end

  defp wear(character, slot \\ 16, item_id \\ @item) do
    item =
      Repo.insert!(%InventoryItem{
        character_id: character.id,
        item_id: item_id,
        container_type: :equipped,
        slot: slot
      })

    # A raw row: the game's own writes tell the cache themselves.
    BezgelorDb.WornCache.invalidate(character.id)
    item
  end

  defp progress(item), do: Repo.get!(InventoryItem, item.id).imbuement_progress
  defp quest_state(info), do: QuestLog.quest_state(PlayerQuests.quest_log(info), @quest)

  test "the client tables name the quest and its reward" do
    assert [{@quest, reward}] = Imbuements.steps(@item)
    assert reward > 0
    assert Imbuements.supported?(@quest)
    assert Imbuements.budgets(@item, 1) |> Map.fetch!(@crit_severity) > 0
  end

  test "wearing the item gives its imbuement quest; without it nothing is given", ctx do
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    assert quest_state(info) == nil

    wear(ctx.character)
    {info, out} = PlayerQuests.imbuements_changed(info)
    assert quest_state(info) == QuestLog.state(:accepted)
    assert out != []
  end

  test "the kill with the item worn completes the imbuement and adds its bonus", ctx do
    item = wear(ctx.character)
    before = ItemProperties.sum([Inventory.get_items(ctx.character.id, :equipped) |> hd()])
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)

    {info, _} = PlayerQuests.creature_killed(info, @ultrabot)

    assert progress(item) == 1
    assert quest_state(info) == QuestLog.state(:completed)
    assert info.imbued

    after_ = ItemProperties.sum(Inventory.get_items(ctx.character.id, :equipped))
    assert Map.get(after_, @crit_severity, 0.0) > Map.get(before, @crit_severity, 0.0)
  end

  test "a kill without the item worn does not count", ctx do
    item = wear(ctx.character)
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    item |> Ecto.Changeset.change(container_type: :bag, slot: 0) |> Repo.update!()

    {info, _} = PlayerQuests.creature_killed(info, @ultrabot)

    assert quest_state(info) == QuestLog.state(:accepted)
    assert progress(item) == 0
  end

  test "another item with the same imbuement gets the quest again", ctx do
    first = wear(ctx.character)
    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    {info, _} = PlayerQuests.creature_killed(info, @ultrabot)
    first |> Ecto.Changeset.change(container_type: :bag, slot: 0) |> Repo.update!()

    second = wear(ctx.character)
    {info, _} = PlayerQuests.imbuements_changed(info)
    assert quest_state(info) == QuestLog.state(:accepted)

    {_info, _} = PlayerQuests.creature_killed(info, @ultrabot)
    assert progress(first) == 1
    assert progress(second) == 1
  end

  describe "Academy Award" do
    @academy_award 9_777
    @training_paddles 50_599

    for {difficulty, level, wrathbone} <- [{:normal, 16, 67_944}, {:veteran, 50, 71_226}] do
      test "#{difficulty} Wrathbone's kill completes the equipped Medic weapon's imbuement",
           ctx do
        assert {:ok, %{objectives: [%{id: 18_742, type: 2, data: 67_944, target_group: 12_310}]}} =
                 Info.get(@academy_award)

        item = wear(ctx.character, 16, @training_paddles)
        info = %{ctx.info | character: %{ctx.character | class: 4, level: unquote(level)}}

        {info, _} = PlayerQuests.imbuements_changed(info)

        assert QuestLog.quest_state(PlayerQuests.quest_log(info), @academy_award) ==
                 QuestLog.state(:accepted)

        # A different Academy boss does not fulfill the imbuement.
        {info, _} = PlayerQuests.creature_killed(info, 67_475)
        assert progress(item) == 0

        {info, _} = PlayerQuests.creature_killed(info, unquote(wrathbone))

        assert QuestLog.quest_state(PlayerQuests.quest_log(info), @academy_award) ==
                 QuestLog.state(:completed)

        assert progress(item) == 1
      end
    end
  end

  test "a done item asks for nothing more", ctx do
    item = wear(ctx.character)
    item |> Ecto.Changeset.change(imbuement_progress: 1) |> Repo.update!()

    {info, _} = PlayerQuests.imbuements_changed(ctx.info)
    assert quest_state(info) == nil
  end
end

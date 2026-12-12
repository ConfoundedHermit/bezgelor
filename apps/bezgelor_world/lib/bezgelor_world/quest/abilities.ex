defmodule BezgelorWorld.Quest.Abilities do
  @moduledoc """
  Quest abilities: the spells a SpellSuccess objective asks the player to cast
  ("Release Saved critters in a safe place": Spell4 34448 "Q6674 Releasing
  Critters").

  For most of them no client table says how the player gets them: of the 28
  SpellSuccess objectives of the level 1-15 quests, 19 have no link at all; 3
  are the Proxy of a spell nothing grants (Moodoo Voodoo's 46291, cast by
  34610), 3 are in an ActionBarShortcutSet, 2 are cast by the quest's own item
  (A Freebot Puzzle: ItemSpecial `spell4IdOnActivate` 25306) and 1 by another
  item (docs/research/2026-10-20-quest-ability-links.md). But the client has a
  message for it: ServerQuestSpellShortcut (0x0176). Its handler
  (0x1403b9fb0) files the spell under (spell, reason, source), fires
  `AddSpellShortcut`, and the quest tracker draws "Use quest ability" with the
  `CastObjectiveAbility` key on the quest (reason 1, source = quest id) or on
  one objective (reason 2, source = QuestObjective id). The key sends
  ClientCastObjectiveAbility (0x009D) naming the Spell4 id. NexusForever has
  both messages but no code for either.

  So the design (docs/design/designed-values.md, "Quest abilities"): while a
  quest is Accepted, every unfinished SpellSuccess objective of it
  (QuestObjectiveType 11, 13, 35, 36; `data` the Spell4 id) is a shortcut on
  that objective (a sequential objective waits until those before it are
  done); the shortcut goes when the objective is done or the quest ends.
  ClientCastObjectiveAbility casts the spell only if it is one of those.

  The shortcut carries the spell the player casts, which is not always the
  objective's: when the objective's spell is the child of a Proxy effect
  (Spell4Effects type 0x1A, `dataBits00` the child) and no table grants the
  parent (no ItemSpecial casts it), the parent is the quest ability and the
  child is what its Proxy casts. The parent holds the caster's visual and
  animation and its area; the child is the effect on each target
  (Moodoo Voodoo: 34610 "Fear Fetish Mojo" proxies 46291 "Moodie Fear Proxy
  Effect" on up to 5 targets, `dataBits04`), and it is the child's
  SpellSuccess, cast by the player through the Proxy, that credits the
  objective, once per target. `tracked_spell/1` is that rule.

  A third kind: an ActivateEntity objective whose `data` is a Spell4 that advances its own quest
  with QuestAdvanceObjective rows (0x2A), cast by no item. That spell is the ability of every
  unfinished step it advances, and its rows do the crediting, each behind its own prerequisite
  ("Indigenous Mapping" 6963: Spell4 36553 "Release Mapjabbit", one row per place, InSubZone on
  the caster). Read from the tables; the two quests of this shape are 6963 and 6966.

  Where the button goes: the tracker draws an objective's ability only on the rows
  `Quest:GetVisibleObjectiveData()` returns (QuestTracker.lua `DrawObjective`), so a hidden objective
  (QuestObjective flag 0x08) would carry an ability nobody sees. Its shortcut goes on the quest
  instead (reason 1, `DrawQuestSpell`: "Use quest ability" under the quest), once for all the
  quest's hidden objectives that want it: the three hidden digs of Sylvan Test of Spirit (7023,
  Spell4 38040 "Q7023 Dig"). Designed, docs/design/designed-values.md, "Quest abilities".

  Supported quest items also get a shortcut while their objectives are open.
  The shortcut uses an eligible item from the player's bags, rather than casting
  its spell directly, so it keeps inventory checks and activation credit.

  Pure: `wanted/1` is the set of `{spell4_id, objective_id}` a quest log
  calls for; `packets/2` turns a change of that set into packets.
  """

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerQuestSpellShortcut
  alias BezgelorWorld.Quest.{Info, QuestLog, ZoneAbilities}

  @spell_success_types [11, 13, 35, 36]

  @proxy_effect 0x1A

  # Visible use-item objectives with verified bag casts. The spell comes from
  # ItemSpecial. The two Loftite Railgun variants share a shortcut.
  @item_objectives %{
    4849 => [6938, 12_639],
    5205 => [7142],
    6434 => [12_397],
    6553 => [12_444],
    6589 => [12_448],
    6603 => [12_452],
    6606 => [12_464],
    7038 => [12_573],
    7091 => [12_689]
  }

  # Quest2's objective columns.
  @quest_objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]

  @type shortcut :: {spell4_id :: non_neg_integer(), objective_id :: non_neg_integer()}

  @doc "QuestObjectiveTypes whose `data` is a Spell4 id the player must cast."
  def spell_success_types, do: @spell_success_types

  @doc """
  The shortcuts `log` calls for: unfinished SpellSuccess objectives of Accepted quests, and
  unfinished objectives with a zone ability (`BezgelorWorld.Quest.ZoneAbilities`) or
  a supported quest item shortcut.
  """
  @spec wanted(QuestLog.t()) :: MapSet.t(shortcut())
  def wanted(log) do
    accepted = QuestLog.state(:accepted)

    for quest <- QuestLog.active(log),
        quest.state == accepted,
        {:ok, info} <- [Info.get(quest.id)],
        {cast, o, index} <- objective_casts(quest.id, info),
        Enum.at(quest.objectives, index, 0) < Info.max_progress(o),
        QuestLog.can_update?(quest, info, o, index),
        into: MapSet.new(),
        do: {shortcut_spell(cast), o.id}
  end

  # `{cast, objective, index}` for each objective with a shortcut.
  defp objective_casts(quest_id, info) do
    indexed = Enum.with_index(info.objectives)

    own =
      for {o, index} <- indexed, spell = objective_spell(o), spell != nil, do: {spell, o, index}

    advancing =
      for {o, _} <- indexed,
          {spell, indexes} <- self_advancing(quest_id, o),
          {target, index} <- indexed,
          index in indexes,
          do: {spell, target, index}

    item_casts =
      for {o, index} <- indexed,
          {spell, _} <- objective_items(o.id),
          do: {{:item, spell}, o, index}

    Enum.uniq(own ++ advancing ++ item_casts)
  end

  defp shortcut_spell({:item, spell}), do: spell
  defp shortcut_spell(spell), do: tracked_spell(spell)

  # These clickies have no ItemSpecial prerequisite. Leave gated items to the
  # inventory handler, which also handles once-per-character completion gates.
  defp objective_items(objective_id) do
    for item_id <- Map.get(@item_objectives, objective_id, []),
        %{spell4IdOnActivate: spell, prerequisiteIdGeneric00: 0}
        when is_integer(spell) and spell > 0 <- [Store.get_item_special(item_id)],
        do: {spell, item_id}
  end

  # ActivateEntity (5) objective whose `data` is a Spell4 that advances the objective's own quest
  # with QuestAdvanceObjective (0x2A) effects, and that no item casts: the player's way to do
  # those steps, though no table gives it ("Release a mapjabbit in ...", Indigenous Mapping
  # 6963: Spell4 36553 "Release Mapjabbit", four QuestAdvanceObjective rows for steps 0 to 3,
  # each behind an InSubZone prerequisite on the caster). `[{spell, [index]}]`.
  @activate_entity 5
  @quest_advance_objective 0x2A

  defp self_advancing(quest_id, %{type: @activate_entity, data: spell}) when spell > 0 do
    case Map.get(index().quest_advances, spell) do
      %{^quest_id => indexes} ->
        if MapSet.member?(index().item_spells, spell), do: [], else: [{spell, indexes}]

      _ ->
        []
    end
  end

  defp self_advancing(_quest_id, _objective), do: []

  @doc """
  The spell the player casts for an objective whose SpellSuccess spell is `spell4_id`:
  `spell4_id` itself, or the parent that Proxies it when no table grants that parent
  (an ItemSpecial's `spell4IdOnActivate`). Followed up the chain; with several parents
  the lowest id (the rows are the same quest's own tiers).
  """
  @spec tracked_spell(non_neg_integer()) :: non_neg_integer()
  def tracked_spell(spell4_id), do: tracked_spell(spell4_id, [spell4_id])

  defp tracked_spell(spell4_id, seen) do
    index = index()

    parents =
      index.parents
      |> Map.get(spell4_id, [])
      |> Enum.reject(&(&1 in seen or MapSet.member?(index.item_spells, &1)))

    case Enum.min(parents, fn -> nil end) do
      nil -> spell4_id
      parent -> tracked_spell(parent, [parent | seen])
    end
  end

  @doc "Build the spell index now (it reads the Spell4Effect table whole), not at the first quest log that needs it."
  @spec warm() :: :ok
  def warm do
    index()
    :ok
  end

  # child spell => the spells whose Proxy effect casts it, and the spells items cast. Built
  # once from the client tables (a Proxy row with dataBits08 = 1 names a Spell4Base, not a spell).
  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        parents =
          for e <- Store.list(:spell4_effects),
              Map.get(e, :effectType) == @proxy_effect,
              Map.get(e, :dataBits08, 0) != 1,
              child = Map.get(e, :dataBits00, 0),
              child > 0 and child != e.spellId,
              reduce: %{} do
            acc -> Map.update(acc, child, [e.spellId], &[e.spellId | &1])
          end

        item_spells =
          for s <- Store.list(:item_specials),
              spell = Map.get(s, :spell4IdOnActivate, 0),
              is_integer(spell) and spell > 0,
              into: MapSet.new(),
              do: spell

        # spell => %{quest_id => [objective index]}: its QuestAdvanceObjective rows
        # (dataBits00 the Quest2 id, dataBits01 the 0-based objective index).
        quest_advances =
          for e <- Store.list(:spell4_effects),
              Map.get(e, :effectType) == @quest_advance_objective,
              quest_id = Map.get(e, :dataBits00, 0) || 0,
              quest_id > 0,
              reduce: %{} do
            acc ->
              index = Map.get(e, :dataBits01, 0) || 0

              Map.update(acc, e.spellId, %{quest_id => [index]}, fn by_quest ->
                Map.update(by_quest, quest_id, [index], &Enum.uniq([index | &1]))
              end)
          end

        # objective id => its quest, for the hidden objectives (QuestObjective flag 0x08).
        hidden =
          for quest <- Store.list(:quests),
              key <- @quest_objective_keys,
              id = Map.get(quest, key, 0),
              is_integer(id) and id > 0,
              {:ok, o} <- [Store.get_quest_objective(id)],
              Info.hidden?(%{flags: Map.get(o, :flags, 0) || 0}),
              into: %{},
              do: {id, quest.id}

        index = %{
          parents: parents,
          item_spells: item_spells,
          quest_advances: quest_advances,
          hidden: hidden,
          spell_advanced: spell_advanced(quest_advances, item_spells)
        }

        :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  # ids of the ActivateEntity objectives that a self-advancing quest spell advances
  # (`self_advancing/2`): the quest's objectives are listed in order and the spell's
  # QuestAdvanceObjective rows name them by index, so the index of a step whose own `data` is 0
  # ("Release a mapjabbit on the Horizon Plateau", 6963 step 3, QuestObjective 12895) belongs to
  # the spell its sibling steps name in `data`, as those siblings do.
  defp spell_advanced(quest_advances, item_spells) do
    for {spell, by_quest} <- quest_advances,
        not MapSet.member?(item_spells, spell),
        {quest_id, indexes} <- by_quest,
        {:ok, quest} <- [Store.get_quest(quest_id)],
        rows = for(key <- @quest_objective_keys, do: objective_row(Map.get(quest, key))),
        Enum.any?(rows, &match?(%{type: @activate_entity, data: ^spell}, &1)),
        index <- indexes,
        %{type: @activate_entity, id: id} <- [Enum.at(rows, index)],
        into: MapSet.new(),
        do: id
  end

  defp objective_row(id) when is_integer(id) and id > 0 do
    case Store.get_quest_objective(id) do
      {:ok, row} ->
        %{
          id: id,
          type: Map.get(row, :type),
          data: Map.get(row, :data, 0) || 0
        }

      _ ->
        nil
    end
  end

  defp objective_row(_id), do: nil

  @doc """
  Is QuestObjective `objective_id` an ActivateEntity that a quest ability advances
  (`self_advancing/2`)? It is done by casting that spell, not by coming to its marker
  (`BezgelorWorld.Quest.ObjectiveRules.location_objective?/1`).
  """
  @spec spell_advanced?(term()) :: boolean()
  def spell_advanced?(objective_id), do: MapSet.member?(index().spell_advanced, objective_id)

  defp objective_spell(%{type: type, data: data}) when type in @spell_success_types and data > 0, do: data
  # Small Modifications (5625): the kill step still asks for the Aggression
  # Enhancer after the one-cast SpellSuccess step is finished.
  defp objective_spell(%{id: 8388}), do: 30_849
  defp objective_spell(%{id: id}), do: ZoneAbilities.spell_for(id)

  @doc "Whether the player may cast quest spell `spell4_id` now."
  @spec allowed?(QuestLog.t(), non_neg_integer()) :: boolean()
  def allowed?(log, spell4_id),
    do: Enum.any?(wanted(log), fn {spell, _} -> spell == spell4_id end)

  @doc "Whether an open shortcut is a spell cast or uses one of the given item IDs."
  @spec cast_source(QuestLog.t(), non_neg_integer()) ::
          :spell | {:item, nonempty_list(pos_integer())} | nil
  def cast_source(log, spell4_id) do
    Enum.reduce_while(wanted(log), nil, fn
      {^spell4_id, objective_id}, _ ->
        case for({^spell4_id, item_id} <- objective_items(objective_id), do: item_id) do
          [] -> {:cont, :spell}
          ids -> {:halt, {:item, ids}}
        end

      _, result ->
        {:cont, result}
    end)
  end

  @doc """
  ServerQuestSpellShortcut packets (`{:player, opcode, binary}`, as
  `BezgelorWorld.Zone.PlayerQuests` returns them) for the change from `old` to
  `new`: removals first, then additions.
  """
  @spec packets(MapSet.t(shortcut()), MapSet.t(shortcut())) :: [{:player, atom(), binary()}]
  def packets(old, new) do
    {old, new} = {tracker(old), tracker(new)}
    removed = MapSet.difference(old, new) |> Enum.sort()
    added = MapSet.difference(new, old) |> Enum.sort()
    Enum.map(removed, &packet(&1, false)) ++ Enum.map(added, &packet(&1, true))
  end

  # The tracker's shortcuts for a set of `{spell4_id, objective_id}`: `{spell4_id, reason, source}`,
  # on the objective, or on its quest when the objective is hidden (the tracker draws no row for it).
  defp tracker(shortcuts) do
    hidden = index().hidden

    for {spell4_id, objective_id} <- shortcuts, into: MapSet.new() do
      case Map.fetch(hidden, objective_id) do
        {:ok, quest_id} -> {spell4_id, ServerQuestSpellShortcut.reason_quest(), quest_id}
        :error -> {spell4_id, ServerQuestSpellShortcut.reason_objective(), objective_id}
      end
    end
  end

  @doc "All shortcuts of `log` as add packets (world entry)."
  @spec entry_packets(QuestLog.t()) :: [{atom(), binary()}]
  def entry_packets(log),
    do: for({:player, opcode, data} <- packets(MapSet.new(), wanted(log)), do: {opcode, data})

  defp packet({spell4_id, reason, source_id}, add) do
    packet = %ServerQuestSpellShortcut{
      spell4_id: spell4_id,
      reason: reason,
      source_id: source_id,
      add: add
    }

    {:ok, writer} = ServerQuestSpellShortcut.write(packet, BezgelorProtocol.PacketWriter.new())
    {:player, ServerQuestSpellShortcut.opcode(), BezgelorProtocol.PacketWriter.to_binary(writer)}
  end
end

defmodule BezgelorWorld.Spell.CooldownModifier do
  @moduledoc """
  ModifySpellCooldown (Spell4Effects effectType 73), as the client applies it
  (WildStar64.exe 1.7.8.16042; `docs/design/designed-values.md`, "ModifySpellCooldown").

  The effect's class (built by the effect factory 0x140718120, case 0x49, init
  0x1405d9850) copies dataBits00-03 into a modifier; its apply (0x1405d9930 ->
  0x14046b7f0 -> 0x14046b920) walks the unit's running cooldowns and changes each
  one the selector matches:

    * dataBits00, the selector, against the cooldown's spell (Lua `Spell:GetId` /
      `GetBaseSpellId` read the same fields): 0 its Spell4Base (dataBits01 a
      Spell4Base id, every tier), 1 its Spell4 id, 2 a spell group it belongs to
      (Spell4GroupList), 3 one of its shared cooldown ids (spellCoolDownId00-02).
      Any other value matches every cooldown (no row has one).
    * dataBits02, the mode, with dataBits03 a float `value` and `remaining` the
      cooldown's remaining ms: 0 `remaining x value`, never more (a negative
      product leaves it); 1 `remaining x value`; 2 `remaining + value` (at least 0);
      3 `value`. Other modes leave it unchanged.

  Only running cooldowns change, those of the unit the row lands on: the caster's own for a row
  on the caster, the target's for one on another unit (`Spell.Caster.modify_cooldown/3`: the
  Spellslinger's Affinity heal shortens the healed ally's group 8 cooldowns). The developers' test spells say the same in
  their tooltips: "Reduces 29212 by 30 seconds" (29214: selector 1, mode 2,
  -30000), "Sets 29212 to 5s" (29215: 1, 3, 5000), "Reduces Spell Group by 50%"
  (29213: 2, 1, 0.5).

  A row with a duration (or Spell4Effects flags 0x2) is also kept on the unit
  while it lasts and applied to cooldowns as they start (0x14046a890, used by
  `Spell:GetCooldownTime`). `fold/3` is that function. Only the rows that
  shorten (`Spell.AuraEffects.shortens_cooldown?/1`) are kept; the set-to rows
  (mode 3) and the ones that could lengthen are not (designed-values.md). The
  selector 3 ids are the spell's spellCoolDownId00-02, so a timed reduction that
  names a global cooldown id is not applied to the global cooldown.
  """

  alias BezgelorData.Store

  @type modifier ::
          {:modify_cooldown, selector :: integer(), id :: integer(), mode :: integer(),
           value :: float()}

  @doc "Does the modifier's selector (dataBits00, dataBits01) match the cooldown of `spell4_id`?"
  @spec matches?(integer(), integer(), non_neg_integer()) :: boolean()
  def matches?(0, base_id, spell4_id), do: base_spell(spell4_id) == base_id
  def matches?(1, id, spell4_id), do: spell4_id == id
  def matches?(2, group, spell4_id), do: group in Store.get_spell4_groups(spell4_id)

  def matches?(3, cooldown_id, spell4_id),
    do: cooldown_id in Store.get_spell4_cooldown_ids(spell4_id)

  def matches?(_selector, _id, _spell4_id), do: true

  @doc "The remaining ms after a mode (dataBits02) with `value` (dataBits03) acts on `remaining` ms."
  @spec remaining(integer(), non_neg_integer(), float()) :: non_neg_integer()
  def remaining(0, remaining, value) do
    case trunc(remaining * value) do
      ms when ms >= 0 and ms < remaining -> ms
      _ -> remaining
    end
  end

  def remaining(1, remaining, value), do: clamp(remaining * value)
  def remaining(2, remaining, value), do: clamp(remaining + trunc(value))
  def remaining(3, _remaining, value), do: clamp(value)
  def remaining(_mode, remaining, _value), do: remaining

  @doc """
  A cooldown of `base` ms of `spell4_id` after the unit's lasting modifiers
  (`mods`, `{:modify_cooldown, selector, id, mode, value}` in the order they landed), as the client
  folds them (0x14046a890): mode 0 takes `base x value` when that is shorter than `base` (from the
  original, so two do not compound), mode 1 multiplies the running value, 2 adds, 3 sets.
  """
  @spec fold(non_neg_integer(), non_neg_integer(), [modifier()]) :: non_neg_integer()
  def fold(base, spell4_id, mods) do
    Enum.reduce(mods, base, fn {:modify_cooldown, selector, id, mode, value}, acc ->
      cond do
        not matches?(selector, id, spell4_id) -> acc
        mode == 0 -> min(clamp(base * value), base)
        true -> remaining(mode, acc, value)
      end
    end)
  end

  @max_ms 0x7FFF_FFFF

  defp clamp(ms), do: ms |> trunc() |> max(0) |> min(@max_ms)

  defp base_spell(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> spell4.base_spell_id
      :error -> nil
    end
  end
end

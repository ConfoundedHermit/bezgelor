defmodule BezgelorDb.ActionSets do
  @moduledoc """
  A character's Limited Action Sets and ability progression, stored as plain
  data. The shape every other layer uses (the zone, the packets, the portal):

      %{
        active: 0..3,                       # the active action set (characters.active_spec)
        innate: 0..2,                       # the chosen stance / innate ability (characters.innate_index)
        unlocked_specs: [0..3],             # action sets open to the character
        sets: %{0..3 => set},               # saved sets only (an unsaved one is empty / the default)
        unlocked_amps: [integer],           # inlaid AMPs unlocked
        bonus_power: integer,               # AMP power on top of the level's
        bonus_tier_points: integer,         # ability tier points on top of the level's
        last_switch_at: DateTime | nil      # when the action set was last switched
      }

      set = %{
        slots: %{slot => spell4_base_id},   # abilities, slots 0..11
        tiers: %{spell4_base_id => tier},   # tier held by each placed ability (tier 1 omitted)
        amps: [eldan_augmentation_id],
        shortcuts: %{slot => {type, object_id}}  # item / macro / game command shortcuts, slots 12..47
      }

  Saves write the whole state in one transaction, together with the credit
  debit when the change has a price.
  """

  import Ecto.Query

  alias BezgelorDb.{Repo, WriteBehind}
  alias BezgelorDb.Schema.{ActionSet, Character, CharacterAbilityState, CharacterCurrency}

  @type set :: %{
          slots: %{non_neg_integer() => non_neg_integer()},
          tiers: %{non_neg_integer() => pos_integer()},
          amps: [non_neg_integer()],
          shortcuts: %{non_neg_integer() => {non_neg_integer(), non_neg_integer()}}
        }
  @type state :: %{
          active: non_neg_integer(),
          innate: non_neg_integer(),
          unlocked_specs: [non_neg_integer()],
          sets: %{non_neg_integer() => set()},
          unlocked_amps: [non_neg_integer()],
          bonus_power: non_neg_integer(),
          bonus_tier_points: non_neg_integer(),
          last_switch_at: DateTime.t() | nil
        }

  @max_specs 4

  @doc "A state with nothing saved."
  @spec new_state() :: state()
  def new_state do
    %{
      active: 0,
      innate: 0,
      unlocked_specs: [0],
      sets: %{},
      unlocked_amps: [],
      bonus_power: 0,
      bonus_tier_points: 0,
      last_switch_at: nil
    }
  end

  @doc "An empty action set."
  @spec empty_set() :: set()
  def empty_set, do: %{slots: %{}, tiers: %{}, amps: [], shortcuts: %{}}

  @doc "The character's saved state (`new_state/0` for one with nothing saved)."
  @spec load(integer()) :: state()
  def load(character_id) do
    sets =
      from(a in ActionSet, where: a.character_id == ^character_id)
      |> Repo.all()
      |> Map.new(fn set ->
        {set.spec_index,
         %{
           slots: int_keys(set.slots),
           tiers: int_keys(set.tiers),
           amps: set.amps,
           shortcuts: Map.new(set.shortcuts, fn {slot, [type, id]} -> {to_int(slot), {type, id}} end)
         }}
      end)

    {active, innate} =
      case Repo.one(from(c in Character, where: c.id == ^character_id, select: {c.active_spec, c.innate_index})) do
        nil -> {0, 0}
        pair -> pair
      end

    base = %{new_state() | sets: sets, active: active, innate: innate}

    case Repo.get_by(CharacterAbilityState, character_id: character_id) do
      nil ->
        base

      row ->
        %{
          base
          | unlocked_specs: specs_from_mask(row.unlocked_specs),
            unlocked_amps: row.unlocked_amps,
            bonus_power: row.bonus_amp_power,
            bonus_tier_points: row.bonus_tier_points,
            last_switch_at: row.last_spec_change_at
        }
    end
  end

  @doc """
  Save the state: every set in it, the active set and stance, and the
  progression row. Sets that aren't in `state.sets` are left as they are.
  """
  @spec save(integer(), state()) :: :ok | {:error, term()}
  def save(character_id, state) do
    case save_transaction(character_id, state, 0) do
      {:ok, nil} -> :ok
      {:error, _} = error -> error
    end
  end

  @doc "Remove all saved sets without changing the character's ability progression."
  @spec reset_sets(integer()) :: :ok | {:error, term()}
  def reset_sets(character_id) do
    case Repo.transaction(fn ->
           # Serialize with the normal writer, which locks this character first.
           from(c in Character, where: c.id == ^character_id, select: c.id, lock: "FOR UPDATE")
           |> Repo.one()

           from(a in ActionSet, where: a.character_id == ^character_id)
           |> Repo.delete_all()
         end) do
      {:ok, _} -> :ok
      {:error, _} = error -> error
    end
  rescue
    error -> {:error, error}
  catch
    :exit, reason -> {:error, reason}
  end

  @doc "Save a paid change and return the new credit balance only if both writes commit."
  @spec save_with_charge(integer(), state(), pos_integer()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def save_with_charge(character_id, state, price) when is_integer(price) and price > 0 do
    # Drain queued currency gains before locking the character and wallet.
    with :ok <- WriteBehind.flush(character_id, [:currency]) do
      save_transaction(character_id, state, price)
    end
  end

  defp debit!(_character_id, 0, _now), do: nil

  defp debit!(character_id, price, now) do
    # As in Trades, check funds in the same update that changes them.
    query =
      from(c in CharacterCurrency,
        where: c.character_id == ^character_id and c.gold >= ^price,
        select: c.gold
      )

    case Repo.update_all(query, inc: [gold: -price], set: [updated_at: now]) do
      {1, [balance]} -> balance
      {0, _} -> Repo.rollback(:insufficient)
    end
  end

  defp save_transaction(character_id, state, price) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      # Match salvage and crafting: take the character lock before the wallet.
      from(c in Character, where: c.id == ^character_id)
      |> Repo.update_all(set: [active_spec: state.active, innate_index: state.innate])

      balance = debit!(character_id, price, now)

      for {spec, set} <- state.sets, spec in 0..(@max_specs - 1) do
        attrs = %{
          slots: Map.new(set.slots, fn {slot, base} -> {Integer.to_string(slot), base} end),
          tiers: Map.new(set.tiers, fn {base, tier} -> {Integer.to_string(base), tier} end),
          amps: set.amps,
          shortcuts:
            Map.new(set.shortcuts, fn {slot, {type, id}} -> {Integer.to_string(slot), [type, id]} end)
        }

        %ActionSet{}
        |> ActionSet.changeset(Map.merge(attrs, %{character_id: character_id, spec_index: spec}))
        |> Repo.insert!(
          on_conflict: [set: Keyword.new(attrs) ++ [updated_at: now]],
          conflict_target: [:character_id, :spec_index]
        )
      end

      progression = %{
        unlocked_specs: mask_from_specs(state.unlocked_specs),
        unlocked_amps: state.unlocked_amps,
        bonus_amp_power: state.bonus_power,
        bonus_tier_points: state.bonus_tier_points,
        last_spec_change_at: state.last_switch_at
      }

      %CharacterAbilityState{}
      |> CharacterAbilityState.changeset(Map.put(progression, :character_id, character_id))
      |> Repo.insert!(
        on_conflict: [set: Keyword.new(progression) ++ [updated_at: now]],
        conflict_target: [:character_id]
      )

      balance
    end)
  rescue
    error -> {:error, error}
  catch
    :exit, reason -> {:error, reason}
  end

  @doc "The bitmask of unlocked action sets for a list of set indexes."
  @spec mask_from_specs([non_neg_integer()]) :: non_neg_integer()
  def mask_from_specs(specs), do: Enum.reduce(specs, 1, &Bitwise.bor(&2, Bitwise.bsl(1, &1)))

  @doc "The action set indexes in a bitmask (set 0 is always open)."
  @spec specs_from_mask(non_neg_integer()) :: [non_neg_integer()]
  def specs_from_mask(mask) do
    for spec <- 0..(@max_specs - 1), spec == 0 or Bitwise.band(mask, Bitwise.bsl(1, spec)) != 0, do: spec
  end

  defp int_keys(map), do: Map.new(map, fn {k, v} -> {to_int(k), v} end)

  defp to_int(key) when is_integer(key), do: key
  defp to_int(key) when is_binary(key), do: String.to_integer(key)
end

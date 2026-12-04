defmodule BezgelorWorld.Ability.Persistence do
  @moduledoc """
  Where a character's action sets and ability progression are kept while the
  zone instance that owns the player changes them: the database
  (`BezgelorDb.ActionSets`), or, with `config :bezgelor_world, :ability_store,
  :memory` (the zone tests), an ETS table. The zone saves after every change,
  so the connection's world-entry packets (`BezgelorProtocol.AbilityPackets`,
  which read the database) always see the last state.
  """

  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.AbilityPackets
  alias BezgelorWorld.Ability.Wallet
  alias BezgelorWorld.ItemUse

  require Logger

  @table __MODULE__

  @doc "Read a build with its defaults, keeping storage failures distinct from an unsaved build."
  @spec fetch(map()) :: {:ok, ActionSets.state()} | {:error, :storage_unavailable}
  def fetch(character) do
    with {:ok, state} <- fetch_saved(character) do
      {:ok, AbilityPackets.with_defaults(state, character)}
    end
  end

  @doc "The character's build for display only, falling back to defaults if storage is unavailable."
  @spec load(map()) :: ActionSets.state()
  def load(character) do
    case fetch(character) do
      {:ok, state} ->
        state

      {:error, :storage_unavailable} ->
        AbilityPackets.with_defaults(ActionSets.new_state(), character)
    end
  end

  @doc "Save a free change, or return its storage error."
  @spec save(integer(), ActionSets.state()) :: :ok | {:error, :storage_unavailable}
  def save(character_id, state) do
    with {:ok, nil} <- save(character_id, state, 0), do: :ok
  end

  @doc "Save progression and only the supplied sets, leaving omitted sets unchanged."
  @spec save_partial(integer(), ActionSets.state()) :: :ok | {:error, :storage_unavailable}
  def save_partial(character_id, state) do
    case store() do
      :db ->
        save(character_id, state)

      :memory ->
        saved = memory_state(%{id: character_id})
        save(character_id, %{state | sets: Map.merge(saved.sets, state.sets)})
    end
  end

  @doc "Remove saved action sets while retaining the character's progression."
  @spec reset_sets(integer()) :: :ok | {:error, :storage_unavailable}
  def reset_sets(character_id) do
    case store() do
      :db ->
        case ActionSets.reset_sets(character_id) do
          :ok -> :ok
          {:error, reason} -> storage_failure(character_id, "resetting", reason)
        end

      :memory ->
        saved = memory_state(%{id: character_id})
        save(character_id, %{saved | sets: %{}})
    end
  end

  @doc "Save a change and its optional charge, returning the committed balance for a paid database write."
  @spec save(integer(), ActionSets.state(), non_neg_integer()) ::
          {:ok, non_neg_integer() | nil} | {:error, :insufficient | :storage_unavailable}
  def save(character_id, state, price) do
    case store() do
      :memory ->
        ensure_table()

        with {:ok, []} <- Wallet.charge(character_id, price) do
          :ets.insert(@table, {character_id, state})
          {:ok, nil}
        end

      :db when price == 0 ->
        result = with :ok <- ActionSets.save(character_id, state), do: {:ok, nil}
        save_result(character_id, result)

      :db ->
        save_result(character_id, ActionSets.save_with_charge(character_id, state, price))
    end
  end

  @doc "Save a progression item grant only with the item's consumption."
  def save_with_item(character_id, state, use) do
    case store() do
      :db ->
        ItemUse.consume_with(use, fn -> save(character_id, state) end)

      :memory ->
        # The test store cannot join SQL. Update it only after the inventory commits.
        with {:ok, receipt} <- ItemUse.consume_with(use, fn -> :ok end),
             :ok <- save(character_id, state) do
          {:ok, receipt}
        end
    end
  end

  @doc "Forget a character's in-memory state (tests)."
  def reset(character_id) do
    ensure_table()
    :ets.delete(@table, character_id)
    :ok
  end

  defp store, do: Application.get_env(:bezgelor_world, :ability_store, :db)

  @doc "Read stored sets for mutation without filling defaults or pruning the bars."
  @spec fetch_saved(map()) :: {:ok, ActionSets.state()} | {:error, :storage_unavailable}
  def fetch_saved(character) do
    {:ok,
     case store() do
       :db when is_integer(character.id) -> ActionSets.load(character.id)
       :db -> ActionSets.new_state()
       :memory -> memory_state(character)
     end}
  rescue
    error -> storage_failure(Map.get(character, :id), "loading", error)
  catch
    :exit, reason -> storage_failure(Map.get(character, :id), "loading", reason)
  end

  defp save_result(_id, {:ok, _} = result), do: result
  defp save_result(_id, {:error, :insufficient} = error), do: error
  defp save_result(id, {:error, reason}), do: storage_failure(id, "saving", reason)

  defp storage_failure(id, operation, reason) do
    Logger.warning(
      "[Ability] #{operation} the action sets of character #{id} failed: #{inspect(reason)}"
    )

    {:error, :storage_unavailable}
  end

  defp memory_state(%{id: id}) when is_integer(id) do
    ensure_table()

    case :ets.lookup(@table, id) do
      [{_, state}] -> state
      [] -> ActionSets.new_state()
    end
  end

  defp memory_state(_character), do: ActionSets.new_state()

  defp ensure_table do
    if :ets.whereis(@table) == :undefined do
      caller = self()

      spawn(fn ->
        try do
          :ets.new(@table, [:named_table, :public, :set])
        rescue
          ArgumentError -> :already_created
        end

        send(caller, {@table, :ready})
        Process.sleep(:infinity)
      end)

      receive do
        {@table, :ready} -> :ok
      after
        1_000 -> :ok
      end
    end

    :ok
  end
end

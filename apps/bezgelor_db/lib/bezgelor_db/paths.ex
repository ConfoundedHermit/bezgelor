defmodule BezgelorDb.Paths do
  @moduledoc """
  A character's paths (NexusForever `PathManager` / `PathEntry` persistence)
  and path missions.

  Every character has an entry for each of the four paths (0 Soldier,
  1 Settler, 2 Scientist, 3 Explorer). Entries that were never saved read as
  NexusForever's `PathManager.Validate` creates them: the active path unlocked,
  the others locked, no XP. Writes are upserts.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Character, CharacterPath, CharacterPathMission}

  @paths 0..3

  @type entry :: %{
          path: 0..3,
          unlocked: boolean(),
          total_xp: non_neg_integer(),
          level_rewarded: non_neg_integer()
        }

  @type mission :: %{
          mission_id: non_neg_integer(),
          completed: boolean(),
          objective_flags: non_neg_integer(),
          state_flags: non_neg_integer()
        }

  @doc "The four path entries of a character, indexed by path (`active_path` is always unlocked)."
  @spec entries(integer(), 0..3) :: %{(0..3) => entry()}
  def entries(character_id, active_path) do
    saved =
      from(p in CharacterPath, where: p.character_id == ^character_id)
      |> Repo.all()
      |> Map.new(&{&1.path, to_entry(&1)})

    Map.new(@paths, fn path ->
      entry = Map.get(saved, path, %{path: path, unlocked: false, total_xp: 0, level_rewarded: 0})
      {path, if(path == active_path, do: %{entry | unlocked: true}, else: entry)}
    end)
  end

  @doc "The XP earned on a specific path, or zero if the character has no entry for it."
  @spec total_xp(integer(), 0..3) :: non_neg_integer()
  def total_xp(character_id, path) do
    Repo.one(
      from(p in CharacterPath,
        where: p.character_id == ^character_id and p.path == ^path,
        select: p.total_xp
      )
    ) || 0
  end

  @doc "Save a path entry."
  @spec save_entry(integer(), entry()) :: :ok | {:error, term()}
  def save_entry(character_id, %{path: path} = entry) do
    attrs = %{
      character_id: character_id,
      path: path,
      unlocked: entry.unlocked,
      total_xp: entry.total_xp,
      level_rewarded: entry.level_rewarded
    }

    %CharacterPath{}
    |> CharacterPath.changeset(attrs)
    |> Repo.insert(
      on_conflict: [
        set: [
          unlocked: entry.unlocked,
          total_xp: entry.total_xp,
          level_rewarded: entry.level_rewarded,
          updated_at: now()
        ]
      ],
      conflict_target: [:character_id, :path]
    )
    |> ok()
  end

  @doc "Make `path` the character's active path, starting the change cooldown at `at`."
  @spec set_active_path(integer(), 0..3, DateTime.t()) :: :ok | {:error, term()}
  def set_active_path(character_id, path, at \\ DateTime.utc_now()) do
    from(c in Character, where: c.id == ^character_id)
    |> Repo.update_all(set: [active_path: path, path_activated_at: DateTime.truncate(at, :second)])

    :ok
  end

  @doc "When the active path was last changed (nil: never)."
  @spec path_activated_at(integer()) :: DateTime.t() | nil
  def path_activated_at(character_id) do
    Repo.one(from c in Character, where: c.id == ^character_id, select: c.path_activated_at)
  end

  @doc "The path missions the character has unlocked, by mission id."
  @spec missions(integer()) :: %{non_neg_integer() => mission()}
  def missions(character_id) do
    from(m in CharacterPathMission, where: m.character_id == ^character_id)
    |> Repo.all()
    |> Map.new(fn m ->
      {m.mission_id,
       %{
         mission_id: m.mission_id,
         completed: m.completed,
         objective_flags: m.objective_flags,
         state_flags: m.state_flags
       }}
    end)
  end

  @doc "Save a path mission's progress."
  @spec save_mission(integer(), mission()) :: :ok | {:error, term()}
  def save_mission(character_id, %{mission_id: _} = mission) do
    %CharacterPathMission{}
    |> CharacterPathMission.changeset(Map.put(mission, :character_id, character_id))
    |> Repo.insert(
      on_conflict: [
        set: [
          completed: mission.completed,
          objective_flags: mission.objective_flags,
          state_flags: mission.state_flags,
          updated_at: now()
        ]
      ],
      conflict_target: [:character_id, :mission_id]
    )
    |> ok()
  end

  defp to_entry(%CharacterPath{} = p),
    do: %{path: p.path, unlocked: p.unlocked, total_xp: p.total_xp, level_rewarded: p.level_rewarded}

  defp ok({:ok, _}), do: :ok
  defp ok({:error, _} = error), do: error

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end

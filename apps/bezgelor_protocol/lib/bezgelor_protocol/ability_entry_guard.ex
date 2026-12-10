defmodule BezgelorProtocol.AbilityEntryGuard do
  @moduledoc """
  Serialize ability admin edits with login's two reads of the character's build.

  The connection owns the claim from before the map packets are built until the
  zone loads the build. Portal edits claim the same key before choosing an online
  or offline route. Claims go away when their owning process exits.
  """

  def child_spec(_opts), do: Registry.child_spec(keys: :unique, name: __MODULE__)

  @spec claim(non_neg_integer()) :: :ok | {:error, :busy}
  def claim(character_id) do
    case Registry.register(__MODULE__, character_id, nil) do
      {:ok, _} -> :ok
      {:error, {:already_registered, _}} -> {:error, :busy}
    end
  end

  @spec release(non_neg_integer()) :: :ok
  def release(character_id), do: Registry.unregister(__MODULE__, character_id)
end

defmodule BezgelorWorld.Handler.QuestHandler do
  @moduledoc """
  Quest packets (NexusForever `Handler/Quest/*`). Each is parsed here and run in
  the player's zone instance, which owns the quest log
  (`BezgelorWorld.Zone.PlayerQuests`). Handlers aren't told their opcode, so
  there's one handler module per message:

    * `Accept` - ClientQuestAccept (0x035B)
    * `Abandon` - ClientQuestAbandon (0x035A)
    * `Retry` - ClientQuestRetry (0x0365)
    * `Complete` - ClientQuestComplete (0x035D)
    * `SetTracked` - ClientQuestSetTracked (0x0364)
    * `SetIgnore` - ClientQuestSetIgnore (0x035E): the red X on a call, Hide and Unignore in the quest log
    * `CommunicatorAction` - ClientCommunicatorAction (0x0360), which
      NexusForever doesn't handle: the client offered a quest through a
      communicator call (Mentioned) or withdrew it
    * `Share` / `ShareResult` - ClientQuestShare (0x045F) / ClientQuestShareResult (0x045E)
  """

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @doc false
  # Parse `payload` with `module` and run `fun.(zone, guid, packet)` for a player in the world.
  def dispatch(module, payload, state, fun) do
    session = state.session_data

    case module.read(PacketReader.new(payload)) do
      {:ok, packet, _reader} ->
        with world_id when not is_nil(world_id) <- session[:world_id],
             guid when not is_nil(guid) <- session[:entity_guid] do
          fun.({world_id, session[:instance_id] || 1}, guid, packet)
        else
          _ -> Logger.debug("[Quest] #{inspect(module)} while not in the world")
        end

      {:error, reason} ->
        Logger.warning("[Quest] Could not parse #{inspect(module)}: #{inspect(reason)}")
    end

    {:ok, state}
  end

  defmodule Accept do
    @moduledoc "ClientQuestAccept (0x035B) -> QuestManager.QuestAdd."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ClientQuestAccept
    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch(ClientQuestAccept, payload, state, fn zone, guid, packet ->
        ZoneInstance.quest_accept(zone, guid, packet.quest_id, packet.location, packet.bag_index)
      end)
    end
  end

  defmodule Abandon do
    @moduledoc "ClientQuestAbandon (0x035A) -> QuestManager.QuestAbandon."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ClientQuestAbandon
    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch(ClientQuestAbandon, payload, state, fn zone, guid, packet ->
        ZoneInstance.quest_abandon(zone, guid, packet.quest_id)
      end)
    end
  end

  defmodule Retry do
    @moduledoc "ClientQuestRetry (0x0365) -> QuestManager.QuestRetry."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ClientQuestRetry
    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch(ClientQuestRetry, payload, state, fn zone, guid, packet ->
        ZoneInstance.quest_retry(zone, guid, packet.quest_id)
      end)
    end
  end

  defmodule Complete do
    @moduledoc "ClientQuestComplete (0x035D) -> QuestManager.QuestComplete."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ClientQuestComplete
    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch(ClientQuestComplete, payload, state, fn zone, guid, packet ->
        ZoneInstance.quest_complete(
          zone,
          guid,
          packet.quest_id,
          packet.reward_selection,
          packet.communicator
        )
      end)
    end
  end

  defmodule SetTracked do
    @moduledoc "ClientQuestSetTracked (0x0364) -> QuestManager.QuestTrack."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ClientQuestSetTracked
    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch(ClientQuestSetTracked, payload, state, fn zone, guid, packet ->
        ZoneInstance.quest_track(zone, guid, packet.quest_id, packet.tracked)
      end)
    end
  end

  defmodule SetIgnore do
    @moduledoc "ClientQuestSetIgnore (0x035E) -> QuestManager.QuestIgnore (`BezgelorWorld.Quest.QuestLog.set_ignored/3`)."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Packets.World.ClientQuestSetIgnore
    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch(ClientQuestSetIgnore, payload, state, fn zone, guid, packet ->
        ZoneInstance.quest_ignore(zone, guid, packet.quest_id, packet.ignore)
      end)
    end
  end

  defmodule CastObjectiveAbility do
    @moduledoc """
    ClientCastObjectiveAbility (0x009D): the quest ability key. NexusForever
    has the message and no handler; the zone casts the spell if a quest
    objective of the player calls for it (`BezgelorWorld.Quest.Abilities`).

    The packet's position is the point a ground-targeted spell (Spell4TargetMechanics
    targetType 4: Fear Fetish Mojo's 5 m circle) was placed at; the cast is aimed there
    (`ground_position`). The client made its own spell object for the press, as for
    ClientCastSpell, so the cast is answered with ServerSpellConfirmCast (`confirm_cast`).
    """
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.Handler.CastSpellHandler
    alias BezgelorProtocol.Packets.World.ClientCastObjectiveAbility
    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch(ClientCastObjectiveAbility, payload, state, fn zone, guid, packet ->
        ZoneInstance.cast_objective_ability(zone, guid, %{
          spell4_id: packet.spell4_id,
          target_id: packet.target_unit_id,
          client_cast_id: packet.client_cast_id,
          ground_position: packet.position,
          confirm_cast: CastSpellHandler.confirm_cast?(packet)
        })
      end)
    end
  end

  @doc false
  # ClientQuestShare / ClientQuestShareResult (read with ClientGroup's readers).
  def dispatch_share(opcode, payload, state, fun) do
    session = state.session_data

    with {:ok, message} <- BezgelorProtocol.Packets.World.ClientGroup.read(opcode, payload),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      fun.({world_id, session[:instance_id] || 1}, guid, message)
    else
      {:error, reason} -> Logger.warning("[Quest] Could not parse #{opcode}: #{inspect(reason)}")
      _ -> Logger.debug("[Quest] #{opcode} while not in the world")
    end

    {:ok, state}
  end

  defmodule Share do
    @moduledoc "ClientQuestShare (0x045F) -> BezgelorWorld.Group.QuestShare (a TODO in NexusForever)."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch_share(:client_quest_share, payload, state, fn zone, guid, m ->
        ZoneInstance.quest_share(zone, guid, m.quest_id)
      end)
    end
  end

  defmodule ShareResult do
    @moduledoc "ClientQuestShareResult (0x045E): accept or decline a shared quest."
    @behaviour BezgelorProtocol.Handler

    alias BezgelorWorld.Handler.QuestHandler

    @impl true
    def handle(payload, state) do
      QuestHandler.dispatch_share(:client_quest_share_result, payload, state, fn zone, guid, m ->
        ZoneInstance.quest_share_result(zone, guid, m.quest_id, m.accept)
      end)
    end
  end

  defmodule CommunicatorAction do
    @moduledoc """
    ClientCommunicatorAction (0x0360) -> Mentioned quest (QuestManager.QuestMention).

    The client sends it as soon as it has loaded a world, before
    ClientEnteredWorld (at login and after a world change): with a character
    selected but not yet in the world the action is kept in the session
    (`BezgelorWorld.Quest.EarlyCalls`) and applied by the world entry.
    """
    @behaviour BezgelorProtocol.Handler

    alias BezgelorProtocol.PacketReader
    alias BezgelorProtocol.Packets.World.ClientCommunicatorAction
    alias BezgelorWorld.Handler.QuestHandler
    alias BezgelorWorld.Quest.EarlyCalls

    require Logger

    @impl true
    def handle(payload, state) do
      session = state.session_data

      if session[:entity_guid] == nil and session[:character] != nil do
        early(payload, state)
      else
        QuestHandler.dispatch(ClientCommunicatorAction, payload, state, fn zone, guid, packet ->
          ZoneInstance.communicator_action(zone, guid, packet.quest_id, packet.engaged)
        end)
      end
    end

    defp early(payload, state) do
      case ClientCommunicatorAction.read(PacketReader.new(payload)) do
        {:ok, packet, _reader} ->
          Logger.info(
            "[Quest] Character #{state.session_data[:character].id} communicator action before entering the world: " <>
              "quest #{packet.quest_id} engaged #{packet.engaged} (kept for the world entry)"
          )

          :telemetry.execute([:bezgelor, :quest, :communicator_action_early], %{count: 1}, %{
            quest_id: packet.quest_id,
            engaged: packet.engaged
          })

          pending = EarlyCalls.record(state.session_data[:pending_communicator], packet.quest_id, packet.engaged)
          {:ok, put_in(state.session_data[:pending_communicator], pending)}

        {:error, reason} ->
          Logger.warning("[Quest] Could not parse ClientCommunicatorAction: #{inspect(reason)}")
          {:ok, state}
      end
    end
  end
end

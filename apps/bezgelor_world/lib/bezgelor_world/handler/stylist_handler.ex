defmodule BezgelorWorld.Handler.StylistHandler do
  @moduledoc """
  ClientCharacterAppearanceChange (0x0144): the player saves a new look at a stylist
  (`BezgelorWorld.Appearance.Stylist`, which checks the player is at the stylist it last used
  from the session). Registered in `BezgelorWorld.HandlerRegistration`.
  """
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.Packets.World.ClientCharacterAppearanceChange
  alias BezgelorWorld.Appearance.{Session, Stylist}

  @impl true
  def handle(payload, state) do
    Session.run(
      :client_character_appearance_change,
      ClientCharacterAppearanceChange,
      payload,
      state,
      &Stylist.change/2
    )
  end
end

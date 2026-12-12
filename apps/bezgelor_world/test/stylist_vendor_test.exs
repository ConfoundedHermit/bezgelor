defmodule BezgelorWorld.StylistVendorTest do
  @moduledoc """
  A stylist (Creature2 activationFlags 0x1000) opens the appearance window. Its vendor rows hold only a guessed
  list of bags, so it is not offered as a vendor: offered as one, it opened that shop instead of the window.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Vendor

  @stylists [51_913, 51_914, 65_347, 65_351, 65_465, 71_501, 71_502]

  test "a stylist with only a guessed stock is not a vendor" do
    for id <- @stylists, do: refute(Vendor.offered?(id), "stylist #{id} is offered as a vendor")
  end
end

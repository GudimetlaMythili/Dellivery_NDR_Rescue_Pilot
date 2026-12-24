defmodule NdrRescueWeb.PageController do
  use NdrRescueWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end

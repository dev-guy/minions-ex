defmodule MinionsWeb.PageController do
  use MinionsWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end

  def index(conn, _params) do
    conn |> put_root_layout(html: {MinionsWeb.Layouts, :spa_root}) |> render(:index)
  end
end

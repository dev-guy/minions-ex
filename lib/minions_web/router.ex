defmodule MinionsWeb.Router do
  use MinionsWeb, :router

  use AshAuthentication.Phoenix.Router

  import AshAuthentication.Plug.Helpers

  pipeline :browser do
    plug MinionsWeb.LocalOnly
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MinionsWeb.Layouts, :root}
    plug MinionsWeb.CSRFProtection
    plug :put_secure_browser_headers
    plug :load_from_session
    plug MinionsWeb.IdleTimeout
    plug :set_actor, :user
  end

  pipeline :signed_in do
    plug MinionsWeb.RequireUser
  end

  pipeline :admin do
    plug MinionsWeb.RequireUser
    plug MinionsWeb.RequireAdmin
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :load_from_bearer
    plug :set_actor, :user
  end

  scope "/", MinionsWeb do
    pipe_through :browser

    ash_authentication_live_session :authenticated_routes do
      # in each liveview, add one of the following at the top of the module:
      #
      # If an authenticated user must be present:
      # on_mount {MinionsWeb.LiveUserAuth, :live_user_required}
      #
      # If an authenticated user *may* be present:
      # on_mount {MinionsWeb.LiveUserAuth, :live_user_optional}
      #
      # If an authenticated user must *not* be present:
      # on_mount {MinionsWeb.LiveUserAuth, :live_no_user}
    end
  end

  scope "/", MinionsWeb do
    pipe_through [:browser, :signed_in]

    get "/", PageController, :index
    get "/users", UserController, :index
    post "/users", UserController, :create
    post "/users/:id/password", UserController, :set_password
    post "/session/activity", AuthController, :activity
    post "/rpc/run", AshTypescriptRpcController, :run
    post "/rpc/validate", AshTypescriptRpcController, :validate
    post "/documents/:document_id/images", DocumentImageController, :create
    get "/documents/images/:id", DocumentImageController, :show
    delete "/documents/images/:id", DocumentImageController, :delete
    get "/ash-typescript", PageController, :index
    post "/integrations/linear/connect", LinearController, :connect
    get "/integrations/linear/callback", LinearController, :callback

    # The single-page app's own paths. Each page, tab and linked row is a path;
    # the app reads it, and redirects /directories, the old Checkouts path. Listed
    # after the routes above, which keep priority.
    for page <-
          ~w(documents plans workspace tickets checkouts directories pull-requests sessions settings guide) do
      get "/#{page}", PageController, :index
      get "/#{page}/*path", PageController, :index
    end
  end

  scope "/", MinionsWeb do
    pipe_through :browser

    auth_routes AuthController, Minions.Accounts.User, path: "/auth"

    sign_out_route AuthController, "/sign-out",
      overrides: [MinionsWeb.AuthOverrides, AshAuthentication.Phoenix.Overrides.Default]

    sign_in_route auth_routes_prefix: "/auth",
                  live_view: MinionsWeb.SignInLive,
                  on_mount: [{MinionsWeb.LiveUserAuth, :live_no_user}],
                  overrides: [
                    MinionsWeb.AuthOverrides,
                    AshAuthentication.Phoenix.Overrides.Default
                  ]
  end

  # Other scopes may use custom stacks.
  # scope "/api", MinionsWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:minions, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: MinionsWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  if Application.compile_env(:minions, :dev_routes) do
    import AshAdmin.Router

    scope "/admin" do
      pipe_through [:browser, :admin]

      ash_admin "/"
    end
  end
end

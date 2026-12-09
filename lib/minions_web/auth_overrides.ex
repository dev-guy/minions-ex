defmodule MinionsWeb.AuthOverrides do
  use AshAuthentication.Phoenix.Overrides

  override AshAuthentication.Phoenix.Components.SignIn do
    set :root_class, "w-full max-w-md flex flex-col gap-8"
    # MinionsWeb.SignInLive renders the animated brand mark instead.
    set :show_banner, false
  end

  override AshAuthentication.Phoenix.Components.Banner do
    set :root_class, "minions-auth-banner w-full flex items-start justify-center gap-3"
    set :image_url, "/images/minion-user-cropped.png"
    set :dark_image_url, nil

    set :image_class, "block h-8 w-8 object-contain"
    # The logo and name are not links.
    set :href_url, nil
    set :text, Application.compile_env!(:minions, :app_name)

    set :text_class,
        "m-0 text-3xl leading-none font-semibold tracking-tight text-gray-900 dark:text-white"
  end
end

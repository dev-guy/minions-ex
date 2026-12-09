// The application name, from `config :minions, :app_name` via the page's meta tag.
export const appName =
  document.querySelector<HTMLMetaElement>('meta[name="app-name"]')?.content ??
  "";

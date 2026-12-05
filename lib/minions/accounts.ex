defmodule Minions.Accounts do
  use Ash.Domain, otp_app: :minions, extensions: [AshAdmin.Domain]

  admin do
    show? true
  end

  resources do
    resource Minions.Accounts.Token
    resource Minions.Accounts.User
  end
end

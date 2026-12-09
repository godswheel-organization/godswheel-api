defmodule GodsWheelWeb.AdminAuthController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Accounts
  alias GodsWheelWeb.{JWT, Response}

  def login(conn, %{"email" => email, "password" => password})
      when is_binary(email) and is_binary(password) and password != "" do
    case Accounts.authenticate(email, password) do
      {:ok, %{is_admin: true} = user} -> issue_session(conn, user)
      _ -> invalid_credentials(conn)
    end
  end

  def login(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_credentials_input",
      "Provide a valid email address and a non-empty password."
    )
  end

  def forgot_password(conn, %{"email" => email}) when is_binary(email) do
    :ok = Accounts.request_admin_password_reset(email)

    json(
      conn,
      Response.success(%{
        message:
          "If an administrator account exists for that email, reset instructions will be sent."
      })
    )
  end

  def forgot_password(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "invalid_email",
      "A valid email is required."
    )
  end

  def reset_password(conn, %{"token" => token, "password" => password})
      when is_binary(token) and is_binary(password) do
    case Accounts.reset_admin_password(token, password) do
      {:ok, _user} ->
        json(conn, Response.success(%{message: "Password has been reset successfully."}))

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_password",
          "The new password does not meet the requirements."
        )

      _ ->
        Response.send_error(
          conn,
          :unprocessable_entity,
          "invalid_or_expired_token",
          "The password reset token is invalid or expired."
        )
    end
  end

  def reset_password(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "validation_error",
      "Provide both token and password."
    )
  end

  def me(conn, _params),
    do: json(conn, Response.success(admin_details(conn.assigns.current_user)))

  def logout(conn, _params) do
    :ok = Accounts.revoke_user_session(conn.assigns.current_session_id)
    json(conn, Response.success(%{message: "Logged out successfully."}))
  end

  def logout_all(conn, _params) do
    :ok = Accounts.revoke_all_user_sessions(conn.assigns.current_user.id)
    json(conn, Response.success(%{message: "All sessions have been logged out."}))
  end

  def change_password(conn, %{"current_password" => current, "new_password" => new})
      when is_binary(current) and is_binary(new) do
    case Accounts.change_password(
           conn.assigns.current_user.id,
           conn.assigns.current_session_id,
           current,
           new
         ) do
      {:ok, _user} ->
        json(
          conn,
          Response.success(%{
            message: "Password changed successfully. Other active sessions have been logged out."
          })
        )

      {:error, :wrong_credentials} ->
        Response.send_error(
          conn,
          :forbidden,
          "wrong_credentials",
          "The current password is incorrect."
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        Response.send_changeset_error(
          conn,
          :unprocessable_entity,
          changeset,
          "invalid_password",
          "The new password does not meet the requirements."
        )

      _ ->
        Response.send_error(
          conn,
          :server_error,
          "password_change_failed",
          "Unable to change your password right now."
        )
    end
  end

  def change_password(conn, _params) do
    Response.send_error(
      conn,
      :unprocessable_entity,
      "validation_error",
      "Provide current_password and new_password."
    )
  end

  defp issue_session(conn, user) do
    session_id = Ecto.UUID.generate()

    with {:ok, token, claims} <- JWT.sign(user, session_id),
         {:ok, _session} <- Accounts.create_user_session(user, session_id, token) do
      json(
        conn,
        Response.success(%{
          admin: admin_details(user),
          access_token: token,
          token_type: "Bearer",
          issued_at: DateTime.from_unix!(claims["iat"], :second) |> DateTime.to_iso8601()
        })
      )
    else
      _ ->
        Response.send_error(
          conn,
          :internal_server_error,
          "session_creation_failed",
          "Unable to create authenticated session."
        )
    end
  end

  defp admin_details(user) do
    %{
      id: user.id,
      full_name: user.full_name,
      email: user.email,
      email_verified: not is_nil(user.email_verified_at),
      is_admin: user.is_admin
    }
  end

  defp invalid_credentials(conn) do
    Response.send_error(conn, :unauthorized, "invalid_credentials", "Invalid email or password.")
  end
end

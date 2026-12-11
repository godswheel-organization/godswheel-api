defmodule GodsWheelWeb.Admin.UserController do
  use GodsWheelWeb, :controller

  alias GodsWheel.Accounts
  alias GodsWheelWeb.Response

  def index(conn, params) do
    case Accounts.list_admin_users(params) do
      {:ok, result} ->
        json(conn, Response.success(result))

      {:error, {:invalid_pagination, field}} ->
        message =
          if field == "page_size",
            do: "must be a positive integer no greater than 50",
            else: "must be a positive integer"

        Response.send_validation_errors(conn, %{field => [message]})

      {:error, :invalid_status} ->
        Response.send_validation_errors(conn, %{
          status: ["must be all, verified, unverified, or deactivated"]
        })

      {:error, :invalid_filters} ->
        Response.send_validation_errors(conn, %{search: ["must be a string"]})
    end
  end

  def show(conn, %{"id" => id}) do
    case Accounts.get_admin_user(id) do
      {:ok, user} ->
        json(conn, Response.success(user))

      {:error, :invalid_id} ->
        Response.send_validation_errors(conn, %{id: ["must be a valid UUID"]})

      {:error, :not_found} ->
        not_found(conn)
    end
  end

  def resend_verification(conn, %{"id" => id}) do
    case Accounts.admin_resend_verification_email(id) do
      {:ok, :sent} ->
        Response.send_success(conn, :ok, %{message: "Verification email sent."})

      {:ok, :already_verified} ->
        Response.send_error(
          conn,
          :conflict,
          "email_already_verified",
          "This user's email address is already verified."
        )

      {:ok, :rate_limited} ->
        Response.send_error(
          conn,
          :too_many_requests,
          "verification_resend_rate_limited",
          "A verification email was sent recently. Try again later."
        )

      {:error, :invalid_id} ->
        Response.send_validation_errors(conn, %{id: ["must be a valid UUID"]})

      {:error, :not_found} ->
        not_found(conn)

      {:error, :deactivated} ->
        Response.send_error(
          conn,
          :conflict,
          "account_deactivated",
          "A deactivated account cannot receive a verification email."
        )

      {:error, :delivery_failed} ->
        Response.send_error(
          conn,
          :service_unavailable,
          "verification_email_unavailable",
          "The verification email could not be delivered. Try again later."
        )
    end
  end

  def logout_all(conn, %{"id" => id}) do
    case Accounts.admin_revoke_all_user_sessions(id) do
      {:ok, result} ->
        Response.send_success(
          conn,
          :ok,
          Map.put(result, :message, "All active sessions have been revoked.")
        )

      {:error, :invalid_id} ->
        Response.send_validation_errors(conn, %{id: ["must be a valid UUID"]})

      {:error, :not_found} ->
        not_found(conn)
    end
  end

  def deactivate(conn, %{"id" => id}) do
    case Accounts.admin_deactivate_user(id) do
      {:ok, user} ->
        Response.send_success(conn, :ok, %{
          id: user.id,
          status: "deactivated",
          deactivated_at: user.deactivated_at,
          message: "The account has been deactivated and all active sessions have been revoked."
        })

      {:error, :invalid_id} ->
        Response.send_validation_errors(conn, %{id: ["must be a valid UUID"]})

      {:error, :not_found} ->
        not_found(conn)

      {:error, :not_allowed} ->
        Response.send_error(
          conn,
          :conflict,
          "admin_account_protected",
          "Administrator accounts cannot be deactivated through listener management."
        )
    end
  end

  def reactivate(conn, %{"id" => id}) do
    case Accounts.admin_reactivate_user(id) do
      {:ok, {:reactivated, user}} ->
        Response.send_success(conn, :ok, %{
          id: user.id,
          status: "active",
          deactivated_at: nil,
          message: "The account has been reactivated. The user can sign in again."
        })

      {:ok, {:already_active, user}} ->
        Response.send_success(conn, :ok, %{
          id: user.id,
          status: "active",
          deactivated_at: nil,
          message: "The account is already active."
        })

      {:error, :invalid_id} ->
        Response.send_validation_errors(conn, %{id: ["must be a valid UUID"]})

      {:error, :not_found} ->
        not_found(conn)

      {:error, :not_allowed} ->
        Response.send_error(
          conn,
          :conflict,
          "admin_account_protected",
          "Administrator accounts cannot be reactivated through listener management."
        )
    end
  end

  defp not_found(conn) do
    Response.send_error(conn, :not_found, "user_not_found", "The requested listener does not exist.")
  end
end

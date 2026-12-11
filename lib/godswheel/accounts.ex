defmodule GodsWheel.Accounts do
  import Ecto.Query, warn: false

  require Logger

  alias GodsWheel.Accounts.{
    EmailVerificationToken,
    PasswordResetToken,
    User,
    UserSession
  }

  alias GodsWheel.Repo
  alias GodsWheel.Sermons.SermonBookmark

  @verification_token_ttl_seconds 86_400

  def list_admin_users(params \\ %{})

  def list_admin_users(params) when is_map(params) do
    with {:ok, page} <- positive_integer_param(params, "page", 1),
         {:ok, page_size} <- positive_integer_param(params, "page_size", 10),
         true <- page_size <= 50,
         {:ok, status} <- admin_user_status(params["status"]),
         {:ok, search} <- admin_user_search(params["search"]) do
      base_query = from(user in User, where: user.is_admin == false)
      base_query = maybe_search_admin_users(base_query, search)

      counts = %{
        all: Repo.aggregate(base_query, :count, :id),
        verified:
          Repo.aggregate(
            from(user in base_query,
              where: is_nil(user.deactivated_at) and not is_nil(user.email_verified_at)
            ),
            :count,
            :id
          ),
        unverified:
          Repo.aggregate(
            from(user in base_query,
              where: is_nil(user.deactivated_at) and is_nil(user.email_verified_at)
            ),
            :count,
            :id
          ),
        deactivated:
          Repo.aggregate(
            from(user in base_query, where: not is_nil(user.deactivated_at)),
            :count,
            :id
          )
      }

      filtered_query = filter_admin_users_by_status(base_query, status)
      total = Repo.aggregate(filtered_query, :count, :id)
      offset = (page - 1) * page_size

      users =
        Repo.all(
          from(user in filtered_query,
            order_by: [desc: user.inserted_at, desc: user.id],
            limit: ^page_size,
            offset: ^offset
          )
        )

      metrics = admin_user_metrics(Enum.map(users, & &1.id))

      {:ok,
       %{
         users: Enum.map(users, &admin_user_resource(&1, metrics)),
         counts: counts,
         pagination: %{
           page: page,
           page_size: page_size,
           total: total,
           total_pages: if(total == 0, do: 0, else: div(total + page_size - 1, page_size))
         }
       }}
    else
      false -> {:error, {:invalid_pagination, "page_size"}}
      {:error, reason} -> {:error, reason}
    end
  end

  def list_admin_users(_params), do: {:error, :invalid_filters}

  def get_admin_user(id) when is_binary(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %User{is_admin: false} = user <- Repo.get(User, uuid) do
      metrics = admin_user_metrics([user.id])
      {:ok, admin_user_resource(user, metrics)}
    else
      :error -> {:error, :invalid_id}
      nil -> {:error, :not_found}
      _ -> {:error, :not_found}
    end
  end

  def get_admin_user(_id), do: {:error, :invalid_id}

  def admin_resend_verification_email(id) when is_binary(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id) do
      result =
        Repo.transaction(fn ->
          user =
            Repo.one(
              from(user in User,
                where: user.id == ^uuid and user.is_admin == false,
                lock: "FOR UPDATE"
              )
            )

          case user do
            nil ->
              Repo.rollback(:not_found)

            %User{deactivated_at: deactivated_at} when not is_nil(deactivated_at) ->
              Repo.rollback(:deactivated)

            %User{email_verified_at: verified_at} when not is_nil(verified_at) ->
              :already_verified

            unverified_user ->
              now = DateTime.utc_now() |> DateTime.truncate(:microsecond)
              cooldown_seconds =
                Application.get_env(:godswheel, :verification_resend_cooldown_seconds, 60)

              recent_token_at =
                Repo.one(
                  from(token in EmailVerificationToken,
                    where: token.user_id == ^unverified_user.id,
                    order_by: [desc: token.inserted_at],
                    limit: 1,
                    select: token.inserted_at
                  )
                )

              if recent_token_at &&
                   DateTime.diff(now, recent_token_at, :second) < cooldown_seconds do
                :rate_limited
              else
                {unverified_user, create_email_verification_token!(unverified_user)}
              end
          end
        end)

      case result do
        {:ok, {user, raw_token}} ->
          case deliver_verification_email(user, raw_token) do
            :ok ->
              {:ok, :sent}

            {:error, reason} ->
              Logger.error("Unable to deliver admin-triggered verification email: #{inspect(reason)}")
              invalidate_verification_token(raw_token)
              {:error, :delivery_failed}
          end

        {:ok, status} ->
          {:ok, status}

        {:error, reason} ->
          {:error, reason}
      end
    else
      :error -> {:error, :invalid_id}
    end
  end

  def admin_resend_verification_email(_id), do: {:error, :invalid_id}

  def admin_revoke_all_user_sessions(id) when is_binary(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %User{is_admin: false} = user <- Repo.get(User, uuid) do
      now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

      {revoked_count, _} =
        Repo.update_all(
          from(session in UserSession,
            where:
              session.user_id == ^user.id and session.is_valid == true and
                is_nil(session.revoked_at)
          ),
          set: [is_valid: false, revoked_at: now]
        )

      {:ok, %{revoked_sessions: revoked_count}}
    else
      :error -> {:error, :invalid_id}
      nil -> {:error, :not_found}
      _ -> {:error, :not_found}
    end
  end

  def admin_revoke_all_user_sessions(_id), do: {:error, :invalid_id}

  def admin_deactivate_user(id) when is_binary(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id) do
      now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

      Repo.transaction(fn ->
        user =
          Repo.one(
            from(user in User, where: user.id == ^uuid, lock: "FOR UPDATE")
          )

        case user do
          nil ->
            Repo.rollback(:not_found)

          %User{is_admin: true} ->
            Repo.rollback(:not_allowed)

          %User{deactivated_at: deactivated_at} = user when not is_nil(deactivated_at) ->
            user

          user ->
            case user
                 |> Ecto.Changeset.change(deactivated_at: now)
                 |> Repo.update() do
              {:ok, deactivated_user} ->
                Repo.update_all(
                  from(session in UserSession,
                    where:
                      session.user_id == ^user.id and session.is_valid == true and
                        is_nil(session.revoked_at)
                  ),
                  set: [is_valid: false, revoked_at: now]
                )

                Repo.update_all(
                  from(token in EmailVerificationToken,
                    where: token.user_id == ^user.id and is_nil(token.used_at)
                  ),
                  set: [used_at: now]
                )

                Repo.update_all(
                  from(token in PasswordResetToken,
                    where: token.user_id == ^user.id and is_nil(token.used_at)
                  ),
                  set: [used_at: now]
                )

                deactivated_user

              {:error, changeset} ->
                Repo.rollback(changeset)
            end
        end
      end)
      |> case do
        {:ok, user} -> {:ok, user}
        {:error, reason} -> {:error, reason}
      end
    else
      :error -> {:error, :invalid_id}
    end
  end

  def admin_deactivate_user(_id), do: {:error, :invalid_id}

  def admin_reactivate_user(id) when is_binary(id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id) do
      Repo.transaction(fn ->
        user =
          Repo.one(
            from(user in User, where: user.id == ^uuid, lock: "FOR UPDATE")
          )

        case user do
          nil ->
            Repo.rollback(:not_found)

          %User{is_admin: true} ->
            Repo.rollback(:not_allowed)

          %User{deactivated_at: nil} = user ->
            {:already_active, user}

          %User{} = user ->
            case user
                 |> Ecto.Changeset.change(deactivated_at: nil)
                 |> Repo.update() do
              {:ok, reactivated_user} ->
                {:reactivated, reactivated_user}

              {:error, changeset} ->
                Repo.rollback(changeset)
            end
        end
      end)
      |> case do
        {:ok, result} -> {:ok, result}
        {:error, reason} -> {:error, reason}
      end
    else
      :error -> {:error, :invalid_id}
    end
  end

  def admin_reactivate_user(_id), do: {:error, :invalid_id}

  defp positive_integer_param(params, key, default) do
    case Map.get(params, key) do
      nil ->
        {:ok, default}

      value when is_integer(value) and value > 0 ->
        {:ok, value}

      value when is_binary(value) ->
        case Integer.parse(value) do
          {number, ""} when number > 0 -> {:ok, number}
          _ -> {:error, {:invalid_pagination, key}}
        end

      _ ->
        {:error, {:invalid_pagination, key}}
    end
  end

  defp admin_user_status(nil), do: {:ok, "all"}
  defp admin_user_status(status) when status in ["all", "verified", "unverified", "deactivated"],
    do: {:ok, status}
  defp admin_user_status(_), do: {:error, :invalid_status}

  defp admin_user_search(nil), do: {:ok, nil}
  defp admin_user_search(search) when is_binary(search), do: {:ok, String.trim(search)}
  defp admin_user_search(_), do: {:error, :invalid_filters}

  defp maybe_search_admin_users(query, nil), do: query
  defp maybe_search_admin_users(query, ""), do: query

  defp maybe_search_admin_users(query, search) do
    pattern = "%#{search}%"
    from(user in query, where: ilike(user.full_name, ^pattern) or ilike(user.email, ^pattern))
  end

  defp filter_admin_users_by_status(query, "verified"),
    do: from(user in query, where: is_nil(user.deactivated_at) and not is_nil(user.email_verified_at))

  defp filter_admin_users_by_status(query, "unverified"),
    do: from(user in query, where: is_nil(user.deactivated_at) and is_nil(user.email_verified_at))

  defp filter_admin_users_by_status(query, "deactivated"),
    do: from(user in query, where: not is_nil(user.deactivated_at))

  defp filter_admin_users_by_status(query, _), do: query

  defp admin_user_metrics([]), do: %{}

  defp admin_user_metrics(user_ids) do
    active_sessions =
      Repo.all(
        from(session in UserSession,
          where:
            session.user_id in ^user_ids and session.is_valid == true and
              is_nil(session.revoked_at),
          group_by: session.user_id,
          select: {session.user_id, count(session.id)}
        )
      )
      |> Map.new()

    last_signed_in =
      Repo.all(
        from(session in UserSession,
          where: session.user_id in ^user_ids,
          group_by: session.user_id,
          select: {session.user_id, max(session.inserted_at)}
        )
      )
      |> Map.new()

    saved_sermons =
      Repo.all(
        from(bookmark in SermonBookmark,
          where: bookmark.user_id in ^user_ids,
          group_by: bookmark.user_id,
          select: {bookmark.user_id, count(bookmark.id)}
        )
      )
      |> Map.new()

    %{
      active_sessions: active_sessions,
      last_signed_in: last_signed_in,
      saved_sermons: saved_sermons
    }
  end

  defp admin_user_resource(user, metrics) do
    last_signed_in_at = get_in(metrics, [:last_signed_in, user.id])

    %{
      id: user.id,
      full_name: user.full_name,
      email: user.email,
      email_verified: not is_nil(user.email_verified_at),
      email_verified_at: user.email_verified_at,
      status:
        cond do
          not is_nil(user.deactivated_at) -> "deactivated"
          not is_nil(user.email_verified_at) -> "verified"
          true -> "unverified"
        end,
      deactivated_at: user.deactivated_at,
      joined_at: user.inserted_at,
      last_active_at: user.last_active_at || last_signed_in_at,
      last_signed_in_at: last_signed_in_at,
      signed_in_devices: get_in(metrics, [:active_sessions, user.id]) || 0,
      saved_sermons: get_in(metrics, [:saved_sermons, user.id]) || 0
    }
  end

  def register_user(attrs) do
    changeset = User.registration_changeset(%User{}, attrs)

    if changeset.valid? do
      Repo.transaction(fn ->
        case Repo.insert(changeset) do
          {:ok, user} ->
            token = create_email_verification_token!(user)
            {user, token}

          {:error, changeset} ->
            Repo.rollback(changeset)
        end
      end)
      |> case do
        {:ok, {user, token}} ->
          case deliver_verification_email(user, token) do
            :ok ->
              {:ok, user}

            {:error, reason} ->
              Logger.error("Unable to deliver email verification: #{inspect(reason)}")
              invalidate_verification_token(token)
              {:ok, user}
          end

        {:error, %Ecto.Changeset{} = changeset} ->
          {:error, changeset}

        {:error, reason} ->
          {:error, reason}
      end
    else
      {:error, changeset}
    end
  end

  def change_password(id, current_session_id, current_password, new_password)
      when is_binary(id) and is_binary(current_session_id) and is_binary(current_password) and
             is_binary(new_password) do
    Repo.transaction(fn ->
      case Repo.get(User, id) do
        %User{} = user ->
          if Bcrypt.verify_pass(current_password, user.password_hash) do
            changeset = User.password_changeset(user, %{password: new_password})

            case Repo.update(changeset) do
              {:ok, updated_user} ->
                now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

                Repo.update_all(
                  from(session in UserSession,
                    where:
                      session.user_id == ^user.id and session.id != ^current_session_id and
                        session.is_valid == true
                  ),
                  set: [is_valid: false, revoked_at: now]
                )

                updated_user

              {:error, changeset} ->
                Repo.rollback(changeset)
            end
          else
            Repo.rollback(:wrong_credentials)
          end

        nil ->
          Repo.rollback(:not_found)
      end
    end)
    |> case do
      {:ok, updated_user} -> {:ok, updated_user}
      {:error, reason} -> {:error, reason}
    end
  end

  def change_password(_id, _session_id, _current_password, _new_password),
    do: {:error, :invalid_arguments}

  def authenticate(email, password)
      when is_binary(email) and is_binary(password) do
    normalized_email = email |> String.trim() |> String.downcase()

    user =
      Repo.one(
        from user in User,
          where: user.email == ^normalized_email
      )

    if user && Bcrypt.verify_pass(password, user.password_hash) do
      cond do
        not is_nil(user.deactivated_at) ->
          {:error, :account_deactivated}

        is_nil(user.email_verified_at) ->
          {:error, :email_not_verified}

        true ->
          {:ok, user}
      end
    else
      Bcrypt.no_user_verify()
      {:error, :invalid_credentials}
    end
  end

  def authenticate(_identifier, _password) do
    Bcrypt.no_user_verify()
    {:error, :invalid_credentials}
  end

  def touch_last_active(user_id) when is_binary(user_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    cutoff = DateTime.add(now, -300, :second)

    Repo.update_all(
      from(user in User,
        where:
          user.id == ^user_id and
            (is_nil(user.last_active_at) or user.last_active_at < ^cutoff)
      ),
      set: [last_active_at: now]
    )

    :ok
  end

  def touch_last_active(_user_id), do: :ok

  def get_user(id) when is_binary(id), do: Repo.get(User, id)

  def create_user_session(%User{} = user, session_id, access_token)
      when is_binary(session_id) and is_binary(access_token) do
    %UserSession{}
    |> Ecto.Changeset.change(
      id: session_id,
      user_id: user.id,
      token_hash: hash_token(access_token),
      is_valid: true
    )
    |> Repo.insert()
    |> case do
      {:ok, _session} = result ->
        :ok = touch_last_active(user.id)
        result

      error ->
        error
    end
  end

  def active_session?(session_id, access_token)
      when is_binary(session_id) and is_binary(access_token) do
    token_hash = hash_token(access_token)

    Repo.exists?(
      from session in UserSession,
        where:
          session.id == ^session_id and session.token_hash == ^token_hash and
            session.is_valid == true and is_nil(session.revoked_at)
    )
  end

  def active_session?(_session_id, _access_token), do: false

  def revoke_user_session(session_id) when is_binary(session_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.update_all(
      from(session in UserSession,
        where: session.id == ^session_id and session.is_valid == true
      ),
      set: [is_valid: false, revoked_at: now]
    )

    :ok
  end

  def revoke_all_user_sessions(user_id) when is_binary(user_id) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.update_all(
      from(session in UserSession,
        where: session.user_id == ^user_id and session.is_valid == true
      ),
      set: [is_valid: false, revoked_at: now]
    )

    :ok
  end

  def verify_email(token) when is_binary(token) do
    token_hash = hash_token(token)
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.transaction(fn ->
      verification_token =
        Repo.one(
          from token in EmailVerificationToken,
            where:
              token.token_hash == ^token_hash and is_nil(token.used_at) and
                token.expires_at > ^now,
            lock: "FOR UPDATE"
        )

      if is_nil(verification_token) do
        Repo.rollback(:invalid_or_expired_token)
      end

      user = Repo.get!(User, verification_token.user_id)

      if not is_nil(user.deactivated_at) do
        Repo.rollback(:account_deactivated)
      end

      case user
           |> Ecto.Changeset.change(email_verified_at: now)
           |> Repo.update() do
        {:ok, verified_user} ->
          Repo.update_all(
            from(token in EmailVerificationToken,
              where: token.user_id == ^user.id and is_nil(token.used_at)
            ),
            set: [used_at: now]
          )

          verified_user

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, user} -> {:ok, user}
      {:error, reason} -> {:error, reason}
    end
  end

  def verify_email(_token), do: {:error, :invalid_or_expired_token}

  def resend_verification_email(email) when is_binary(email) do
    normalized_email = email |> String.trim() |> String.downcase()
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    cooldown_seconds = Application.get_env(:godswheel, :verification_resend_cooldown_seconds, 60)

    result =
      Repo.transaction(fn ->
        user =
          Repo.one(
            from user in User,
              where: user.email == ^normalized_email,
              lock: "FOR UPDATE"
          )

        case user do
          %User{email_verified_at: nil, deactivated_at: nil} = unverified_user ->
            recent_token_at =
              Repo.one(
                from token in EmailVerificationToken,
                  where: token.user_id == ^unverified_user.id,
                  order_by: [desc: token.inserted_at],
                  limit: 1,
                  select: token.inserted_at
              )

            if recent_token_at &&
                 DateTime.diff(now, recent_token_at, :second) < cooldown_seconds do
              :rate_limited
            else
              {unverified_user, create_email_verification_token!(unverified_user)}
            end

          _ ->
            :not_applicable
        end
      end)

    case result do
      {:ok, {user, raw_token}} ->
        case deliver_verification_email(user, raw_token) do
          :ok ->
            :ok

          {:error, reason} ->
            Logger.error("Unable to deliver email verification: #{inspect(reason)}")
            invalidate_verification_token(raw_token)
            :ok
        end

      {:ok, :rate_limited} ->
        :ok

      {:ok, :not_applicable} ->
        :ok

      {:error, reason} ->
        Logger.error("Unable to process verification email request: #{inspect(reason)}")
        :ok
    end
  end

  def resend_verification_email(_email), do: :ok

  def request_password_reset(email) when is_binary(email) do
    normalized_email = email |> String.trim() |> String.downcase()

    case Repo.get_by(User, email: normalized_email) do
      %User{email_verified_at: verified_at, deactivated_at: nil} = user
      when not is_nil(verified_at) ->
        create_password_reset_token(user)

      _ ->
        :ok
    end
  end

  def request_password_reset(_email), do: :ok

  def request_admin_password_reset(email) when is_binary(email) do
    normalized_email = email |> String.trim() |> String.downcase()

    case Repo.one(
           from user in User,
             where:
               user.email == ^normalized_email and user.is_admin == true and
                 not is_nil(user.email_verified_at)
         ) do
      %User{} = user -> create_password_reset_token(user)
      _ -> :ok
    end
  end

  def request_admin_password_reset(_email), do: :ok

  defp create_email_verification_token!(user) do
    raw_token = generate_token()
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.update_all(
      from(token in EmailVerificationToken,
        where: token.user_id == ^user.id and is_nil(token.used_at)
      ),
      set: [used_at: now]
    )

    %EmailVerificationToken{}
    |> Ecto.Changeset.change(
      user_id: user.id,
      token_hash: hash_token(raw_token),
      expires_at: DateTime.add(now, @verification_token_ttl_seconds, :second)
    )
    |> Repo.insert!()

    raw_token
  end

  defp deliver_verification_email(user, token) do
    frontend_url =
      Application.get_env(:godswheel, :frontend_url, "http://localhost:3000")
      |> String.trim_trailing("/")

    verification_url = frontend_url <> "/verify-email?token=" <> URI.encode_www_form(token)

    app_url = String.trim_trailing(frontend_url, "/")
    template = GodsWheel.EmailTemplates.verification_email(user, verification_url, app_url)

    email =
      Swoosh.Email.new()
      |> Swoosh.Email.to({user.full_name, user.email})
      |> Swoosh.Email.from(
        Application.get_env(
          :godswheel,
          :from_email,
          {"Godswheel", "no-reply@godswheel.app"}
        )
      )
      |> Swoosh.Email.subject("Confirm your email for GodsWheel")
      |> Swoosh.Email.text_body(template.text)
      |> Swoosh.Email.html_body(template.html)

    case GodsWheel.Mailer.deliver(email) do
      {:ok, _metadata} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp invalidate_verification_token(raw_token) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.update_all(
      from(token in EmailVerificationToken,
        where: token.token_hash == ^hash_token(raw_token)
      ),
      set: [used_at: now]
    )
  end

  defp password_reset_token_ttl_seconds,
    do: Application.get_env(:godswheel, :password_reset_token_ttl_seconds, 900)

  defp create_password_reset_token(user) do
    raw_token = generate_token()
    token_hash = hash_token(raw_token)
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    expires_at =
      DateTime.add(now, password_reset_token_ttl_seconds(), :second)

    result =
      Repo.transaction(fn ->
        Repo.update_all(
          from(token in PasswordResetToken,
            where: token.user_id == ^user.id and is_nil(token.used_at)
          ),
          set: [used_at: now]
        )

        %PasswordResetToken{}
        |> Ecto.Changeset.change(
          user_id: user.id,
          token_hash: token_hash,
          expires_at: expires_at
        )
        |> Repo.insert!()
      end)

    case result do
      {:ok, _reset_token} ->
        case deliver_password_reset_email(user, raw_token) do
          :ok ->
            :ok

          {:error, reason} ->
            Logger.error("Unable to deliver password reset email: #{inspect(reason)}")

            Repo.update_all(
              from(token in PasswordResetToken, where: token.token_hash == ^token_hash),
              set: [used_at: DateTime.utc_now() |> DateTime.truncate(:microsecond)]
            )

            :ok
        end

      {:error, _reason} ->
        :ok
    end
  end

  defp deliver_password_reset_email(user, token) do
    frontend_url =
      Application.get_env(:godswheel, :frontend_url, "http://localhost:3000")
      |> String.trim_trailing("/")

    reset_url = frontend_url <> "/reset-password?token=" <> URI.encode_www_form(token)

    template =
      GodsWheel.EmailTemplates.password_reset_email(
        user,
        reset_url,
        frontend_url,
        password_reset_token_ttl_seconds()
      )

    email =
      Swoosh.Email.new()
      |> Swoosh.Email.to({user.full_name, user.email})
      |> Swoosh.Email.from(
        Application.get_env(
          :godswheel,
          :from_email,
          {"Godswheel", "no-reply@godswheel.app"}
        )
      )
      |> Swoosh.Email.subject("Reset your GodsWheel password")
      |> Swoosh.Email.text_body(template.text)
      |> Swoosh.Email.html_body(template.html)

    case GodsWheel.Mailer.deliver(email) do
      {:ok, _metadata} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  def reset_password(token, password) when is_binary(token) and is_binary(password) do
    token_hash = hash_token(token)
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.transaction(fn ->
      reset_token =
        Repo.one(
          from token in PasswordResetToken,
            where:
              token.token_hash == ^token_hash and is_nil(token.used_at) and
                token.expires_at > ^now,
            lock: "FOR UPDATE"
        )

      if is_nil(reset_token) do
        Repo.rollback(:invalid_or_expired_token)
      end

      user = Repo.get!(User, reset_token.user_id)

      case User.password_changeset(user, %{password: password}) |> Repo.update() do
        {:ok, updated_user} ->
          Repo.update_all(
            from(token in PasswordResetToken,
              where: token.user_id == ^user.id and is_nil(token.used_at)
            ),
            set: [used_at: now]
          )

          Repo.update_all(
            from(session in UserSession,
              where: session.user_id == ^user.id and session.is_valid == true
            ),
            set: [is_valid: false, revoked_at: now]
          )

          updated_user

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, user} -> {:ok, user}
      {:error, reason} -> {:error, reason}
    end
  end

  def reset_password(_token, _password), do: {:error, :invalid_or_expired_token}

  def reset_admin_password(token, password)
      when is_binary(token) and is_binary(password) do
    token_hash = hash_token(token)
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    Repo.transaction(fn ->
      reset_token =
        Repo.one(
          from token in PasswordResetToken,
            join: user in assoc(token, :user),
            where:
              token.token_hash == ^token_hash and is_nil(token.used_at) and
                token.expires_at > ^now and user.is_admin == true,
            lock: "FOR UPDATE"
        )

      if is_nil(reset_token), do: Repo.rollback(:invalid_or_expired_token)

      user = Repo.get!(User, reset_token.user_id)

      case User.password_changeset(user, %{password: password}) |> Repo.update() do
        {:ok, updated_user} ->
          Repo.update_all(
            from(token in PasswordResetToken,
              where: token.user_id == ^user.id and is_nil(token.used_at)
            ),
            set: [used_at: now]
          )

          Repo.update_all(
            from(session in UserSession,
              where: session.user_id == ^user.id and session.is_valid == true
            ),
            set: [is_valid: false, revoked_at: now]
          )

          updated_user

        {:error, changeset} ->
          Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, user} -> {:ok, user}
      {:error, reason} -> {:error, reason}
    end
  end

  def reset_admin_password(_token, _password), do: {:error, :invalid_or_expired_token}

  defp generate_token do
    :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
  end

  defp hash_token(token) do
    :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
  end
end

defmodule GodsWheel.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "users" do
    field :full_name, :string
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :password_hash, :string, redact: true
    field :email_verified_at, :utc_datetime_usec
    field :deactivated_at, :utc_datetime_usec
    field :last_active_at, :utc_datetime_usec
    field :is_admin, :boolean, default: false
    field :accepted_terms, :boolean, virtual: true

    timestamps(type: :utc_datetime_usec)
  end

  def registration_changeset(user, attrs) do
    user
    |> cast(attrs, [:full_name, :email, :password, :accepted_terms])
    |> validate_terms_acceptance(attrs)
    |> update_change(:full_name, &String.trim/1)
    |> update_change(:email, &(&1 |> String.trim() |> String.downcase()))
    |> validate_required([:full_name, :email, :password], message: "is required")
    |> validate_length(:full_name,
      min: 2,
      max: 120,
      message: "must be between 2 and 120 characters"
    )
    |> validate_length(:email, max: 254, message: "must be at most 254 characters")
    |> validate_format(:email, ~r/^[^\s]+@[^\s]+\.[^\s]+$/,
      message: "must be a valid email address"
    )
    |> validate_length(:password, min: 8, max: 72, message: "must be between 8 and 72 characters")
    |> validate_password_byte_length()
    |> unique_constraint(:email)
    |> put_password_hash()
  end

  defp validate_terms_acceptance(changeset, attrs) do
    accepted_terms = Map.get(attrs, :accepted_terms, Map.get(attrs, "accepted_terms"))

    if accepted_terms === true do
      changeset
    else
      add_error(changeset, :accepted_terms, "must be true to accept the Terms and Privacy Notice")
    end
  end

  def password_changeset(user, attrs) do
    user
    |> cast(attrs, [:password])
    |> validate_required([:password], message: "is required")
    |> validate_length(:password, min: 8, max: 72, message: "must be between 8 and 72 characters")
    |> validate_password_byte_length()
    |> put_password_hash()
  end

  defp validate_password_byte_length(changeset) do
    validate_change(changeset, :password, fn :password, password ->
      if byte_size(password) <= 72 do
        []
      else
        [password: "must be at most 72 bytes when encoded as UTF-8"]
      end
    end)
  end

  defp put_password_hash(changeset) do
    case get_change(changeset, :password) do
      nil -> changeset
      password -> put_change(changeset, :password_hash, Bcrypt.hash_pwd_salt(password))
    end
  end
end

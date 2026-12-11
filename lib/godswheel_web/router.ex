defmodule GodsWheelWeb.Router do
  use GodsWheelWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :optional_auth do
    plug GodsWheelWeb.Plugs.OptionalAuth
  end

  pipeline :authenticated_api do
    plug GodsWheelWeb.Plugs.Authenticate
  end

  pipeline :admin_api do
    plug GodsWheelWeb.Plugs.RequireAdmin
  end

  pipeline :dashboard do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :protect_from_forgery
    plug GodsWheelWeb.Plugs.DashboardAuth
  end

  pipeline :fallback do
    plug :accepts, ["html"]
  end

  scope "/api/v1", GodsWheelWeb do
    pipe_through :api

    get "/health", HealthController, :show
    get "/home", HomeController, :show
    get "/health/live", HealthController, :live
    get "/legal/terms", LegalController, :terms
    get "/legal/privacy", LegalController, :privacy
    get "/categories", Sermon.CategoryController, :index
    get "/categories/:category_id/sermon-count", Sermon.CategoryController, :sermon_count
    get "/speakers", Sermon.SpeakerController, :index
    post "/auth/signup", AuthController, :signup
    post "/auth/login", AuthController, :login
    post "/auth/verify-email", AuthController, :verify_email
    post "/auth/resend-verification", AuthController, :resend_verification
    post "/auth/forgot-password", PasswordResetController, :request
    post "/auth/reset-password", PasswordResetController, :reset
  end

  scope "/api/v1", GodsWheelWeb do
    pipe_through [:api, :optional_auth]

    get "/sermons", Sermon.SermonController, :index
    get "/sermons/:id", Sermon.SermonController, :show
    get "/sermons/:id/audio", Sermon.SermonController, :audio
    get "/sermons/:id/thumbnail", Sermon.SermonController, :thumbnail
  end

  scope "/api/v1", GodsWheelWeb do
    pipe_through [:api, :authenticated_api]

    get "/auth/me", AuthController, :me
    post "/auth/logout", AuthController, :logout
    post "/auth/logout-all", AuthController, :logout_all
    get "/sermons/:id/progress", Sermon.SermonUserController, :progress
    post "/sermons/:id/playback-sessions", Sermon.SermonUserController, :record_playback_session
    put "/sermons/:id/progress", Sermon.SermonUserController, :save_progress
    put "/auth/change-password", AuthController, :change_password
    get "/sermons/:id/note", Sermon.SermonUserController, :note
    patch "/sermons/:id/note", Sermon.SermonUserController, :save_note
    post "/sermons/:id/bookmark", Sermon.SermonUserController, :create_bookmark
    delete "/sermons/:id/bookmark", Sermon.SermonUserController, :delete_bookmark
    get "/sermon-bookmarks", Sermon.SermonUserController, :bookmarks
    post "/sermons/:sermon_id/reports", Sermon.SermonReportController, :create
  end

  scope "/api/v1/admin", GodsWheelWeb do
    pipe_through :api

    post "/auth/login", AdminAuthController, :login
    post "/auth/forgot-password", AdminAuthController, :forgot_password
    post "/auth/reset-password", AdminAuthController, :reset_password
  end

  scope "/api/v1/admin", GodsWheelWeb do
    pipe_through [:api, :authenticated_api, :admin_api]

    get "/auth/me", AdminAuthController, :me
    get "/home-curation", Admin.HomeCurationController, :show
    put "/home-curation/draft", Admin.HomeCurationController, :save_draft
    post "/home-curation/publish", Admin.HomeCurationController, :publish
    post "/home-curation/discard", Admin.HomeCurationController, :discard
    get "/users", Admin.UserController, :index
    get "/users/:id", Admin.UserController, :show
    post "/users/:id/resend-verification", Admin.UserController, :resend_verification
    post "/users/:id/logout-all", Admin.UserController, :logout_all
    post "/users/:id/deactivate", Admin.UserController, :deactivate
    post "/users/:id/reactivate", Admin.UserController, :reactivate
    get "/sermon-reports", Admin.SermonReportController, :index
    get "/sermon-reports/:id", Admin.SermonReportController, :show
    patch "/sermon-reports/:id", Admin.SermonReportController, :update
    delete "/sermon-reports/:id", Admin.SermonReportController, :delete
    post "/categories", Admin.CategoryController, :create
    patch "/categories/:id", Admin.CategoryController, :update
    delete "/categories/:id", Admin.CategoryController, :delete
    get "/speakers", Admin.SpeakerController, :index
    post "/speakers", Admin.SpeakerController, :create
    get "/speakers/:id", Admin.SpeakerController, :show
    patch "/speakers/:id", Admin.SpeakerController, :update
    delete "/speakers/:id", Admin.SpeakerController, :delete
    get "/dashboard/overview", Admin.DashboardController, :overview
    get "/dashboard/listening-activity", Admin.DashboardController, :listening_activity
    post "/auth/logout", AdminAuthController, :logout
    post "/auth/logout-all", AdminAuthController, :logout_all
    put "/auth/change-password", AdminAuthController, :change_password
    patch "/sermons/:id", Sermon.SermonController, :update
    delete "/sermons/bulk", Sermon.SermonController, :bulk_delete
    post "/sermons/uploads", Admin.SermonUploadController, :create_single
    post "/sermons/uploads/:upload_id/audio", Admin.SermonUploadController, :upload_single_audio

    post "/sermons/uploads/:upload_id/thumbnail",
         Admin.SermonUploadController,
         :upload_single_thumbnail

    post "/sermons/uploads/:upload_id/finalize", Admin.SermonUploadController, :finalize_single
    post "/sermon-upload-batches", Admin.SermonUploadController, :create

    post "/sermon-upload-batches/:batch_id/sermons/:upload_id/audio",
         Admin.SermonUploadController,
         :upload_audio

    post "/sermon-upload-batches/:batch_id/sermons/:upload_id/thumbnail",
         Admin.SermonUploadController,
         :upload_thumbnail

    post "/sermon-upload-batches/:id/finalize", Admin.SermonUploadController, :finalize
  end

  get "/api/v1/openapi.json", GodsWheelWeb.OpenApiController, :spec
  get "/swagger", GodsWheelWeb.OpenApiController, :swagger_ui

  import Phoenix.LiveDashboard.Router

  scope "/admin" do
    pipe_through :dashboard

    live_dashboard "/dashboard", metrics: GodsWheelWeb.Telemetry
  end

  if Application.compile_env(:godswheel, :dev_routes) do
    scope "/dev" do
      pipe_through [:fetch_session, :protect_from_forgery]

      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  scope "/", GodsWheelWeb do
    pipe_through :fallback

    match :*, "/", OpenApiController, :swagger_ui
    match :*, "/*path", OpenApiController, :swagger_ui
  end
end

defmodule GodsWheelWeb.OpenApiController do
  use GodsWheelWeb, :controller

  def spec(conn, _params) do
    json(conn, specification())
  end

  def swagger_ui(conn, _params) do
    html = """
    <!doctype html>
    <html>
      <head>
        <meta charset="utf-8">
        <title>Godswheel API - Swagger UI</title>
        <link rel="stylesheet" href="https://unpkg.com/swagger-ui-dist@5/swagger-ui.css">
      </head>
      <body>
        <div id="swagger-ui"></div>
        <script src="https://unpkg.com/swagger-ui-dist@5/swagger-ui-bundle.js"></script>
        <script>
          window.onload = () => {
            SwaggerUIBundle({
              url: "/api/v1/openapi.json",
              dom_id: "#swagger-ui",
              deepLinking: true
            });
          };
        </script>
      </body>
    </html>
    """

    conn
    |> put_resp_content_type("text/html")
    |> send_resp(:ok, html)
  end

  defp specification do
    %{
      openapi: "3.1.0",
      info: %{
        title: "Godswheel API",
        version: "0.1.0",
        description: "HTTP API for the Godswheel platform."
      },
      servers: [%{url: "/"}],
      tags: [
        %{name: "Health", description: "Service health checks"},
        %{name: "Authentication", description: "Account registration and authentication"},
        %{
          name: "Admin",
          description: "Administrator authentication and administrative operations"
        },
        %{name: "Home", description: "Published listener-facing home screen content"},
        %{name: "Sermons", description: "Public sermon discovery and catalogue"},
        %{name: "Categories", description: "Public sermon categories"},
        %{name: "Speakers", description: "Public sermon speakers"},
        %{name: "Legal", description: "Public legal documents"}
      ],
      paths: %{
        "/api/v1/home" => %{
          get: %{
            tags: ["Home"],
            summary: "Get published home screen",
            description: "Returns only published home curation: lead sermon, ordered listening picks, and the verse scheduled for the current UTC date. Draft changes are never exposed.",
            responses: %{"200" => %{description: "Published home screen configuration."}}
          }
        },
        "/api/v1/admin/home-curation" => %{
          get: %{
            tags: ["Admin"],
            summary: "Get home curation draft and published configuration",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => %{description: "Draft and published home curation, including the current lock version."},
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/home-curation/draft" => %{
          put: %{
            tags: ["Admin"],
            summary: "Save home curation draft",
            description: "Replaces the complete draft configuration. Saving does not change listener-facing content. The lock_version returned by GET is required to prevent lost updates.",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema: %{
                    type: "object",
                    required: ["config", "lock_version"],
                    properties: %{
                      config: %{
                        type: "object",
                        required: ["lead_sermon", "listening_picks", "verses"],
                        properties: %{
                          lead_sermon: %{
                            type: "object",
                            required: ["mode"],
                            properties: %{
                              mode: %{
                                type: "string",
                                enum: ["newest", "pick_one"],
                                description: "Use newest to feature the latest published sermon, or pick_one to feature sermon_id."
                              },
                              sermon_id: %{
                                type: ["string", "null"],
                                format: "uuid",
                                description: "Required when mode is pick_one; null is allowed when mode is newest."
                              },
                              show_until: %{
                                type: ["string", "null"],
                                format: "date",
                                description: "Optional date after which the lead sermon selection expires."
                              }
                            },
                            additionalProperties: false
                          },
                          listening_picks: %{
                            type: "array",
                            maxItems: 8,
                            description: "Ordered list of sermons shown in the For your listening section. An empty array is allowed.",
                            items: %{
                              type: "object",
                              required: ["sermon_id"],
                              properties: %{
                                sermon_id: %{type: "string", format: "uuid"}
                              },
                              additionalProperties: false
                            }
                          },
                          verses: %{
                            type: "array",
                            description: "Verses scheduled by calendar date. An empty array is allowed; dates must be unique.",
                            items: %{
                              type: "object",
                              required: ["date", "reference", "translation", "text"],
                              properties: %{
                                date: %{type: "string", format: "date", example: "2026-12-11"},
                                reference: %{type: "string", minLength: 1, example: "Proverbs 18:10"},
                                translation: %{type: "string", minLength: 1, example: "KJV"},
                                text: %{type: "string", minLength: 1}
                              },
                              additionalProperties: false
                            }
                          }
                        },
                        additionalProperties: false
                      },
                      lock_version: %{type: "integer", minimum: 1}
                    },
                    example: %{
                      config: %{
                        lead_sermon: %{
                          mode: "pick_one",
                          sermon_id: "c850188e-8781-b4aa-4100-13bd328b7ad9",
                          show_until: "2026-12-12"
                        },
                        listening_picks: [],
                        verses: []
                      },
                      lock_version: 1
                    },
                    additionalProperties: false
                  }
                }
              }
            },
            responses: %{
              "200" => %{description: "Draft saved."},
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "409" => response("The draft changed since it was loaded.", "ErrorResponse"),
              "422" => response("Field-level configuration validation errors.", "ValidationError")
            }
          }
        },
        "/api/v1/admin/home-curation/publish" => %{
          post: %{
            tags: ["Admin"],
            summary: "Publish home curation draft",
            description: "Revalidates selected sermons and atomically replaces the published configuration with the current draft.",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema: object_schema(%{lock_version: %{type: "integer", minimum: 1}}, ["lock_version"])
                }
              }
            },
            responses: %{
              "200" => %{description: "Draft published."},
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "409" => response("The draft changed since it was loaded.", "ErrorResponse"),
              "422" => response("The draft contains invalid or unavailable content.", "ValidationError")
            }
          }
        },
        "/api/v1/admin/home-curation/discard" => %{
          post: %{
            tags: ["Admin"],
            summary: "Discard home curation draft",
            description: "Replaces the draft with the last published configuration.",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema: object_schema(%{lock_version: %{type: "integer", minimum: 1}}, ["lock_version"])
                }
              }
            },
            responses: %{
              "200" => %{description: "Draft discarded."},
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "409" => response("The draft changed since it was loaded.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermons/{sermon_id}/reports" => %{
          post: %{
            tags: ["Sermons"],
            summary: "Report a sermon",
            description:
              "Allows an authenticated user to submit one report per sermon. Only published sermons can be reported.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{
                name: "sermon_id",
                in: "path",
                required: true,
                schema: %{type: "string", format: "uuid"}
              }
            ],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema:
                    object_schema(
                      %{
                        description:
                          string_schema("Details explaining the issue.",
                            minLength: 5,
                            maxLength: 5000
                          )
                      },
                      ["description"]
                    )
                }
              }
            },
            responses: %{
              "201" => %{description: "Report submitted."},
              "404" => response("Published sermon not found.", "ErrorResponse"),
              "409" =>
                response(
                  "The authenticated user has already reported this sermon.",
                  "ErrorResponse"
                ),
              "422" => response("Invalid report description or sermon ID.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/sermon-reports" => %{
          get: %{
            tags: ["Admin"],
            summary: "List sermon reports",
            description:
              "Returns non-deleted reports, newest first. Supports status, sermon_id, user_id, page, and page_size filters.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{
                name: "status",
                in: "query",
                schema: %{
                  type: "string",
                  enum: ["pending", "under_review", "resolved", "dismissed"]
                }
              },
              %{name: "sermon_id", in: "query", schema: %{type: "string", format: "uuid"}},
              %{name: "user_id", in: "query", schema: %{type: "string", format: "uuid"}},
              %{name: "page", in: "query", schema: %{type: "integer", minimum: 1}},
              %{
                name: "page_size",
                in: "query",
                schema: %{type: "integer", minimum: 1, maximum: 100}
              }
            ],
            responses: %{
              "200" => %{description: "Paginated sermon reports."},
              "422" => response("Invalid filters or pagination.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/sermon-reports/{id}" => %{
          get: %{
            tags: ["Admin"],
            summary: "Get sermon report",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => %{description: "Sermon report details."},
              "404" => response("Report not found.", "ErrorResponse")
            }
          },
          patch: %{
            tags: ["Admin"],
            summary: "Update sermon report status",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema:
                    object_schema(
                      %{
                        status: %{
                          type: "string",
                          enum: ["pending", "under_review", "resolved", "dismissed"]
                        }
                      },
                      ["status"]
                    )
                }
              }
            },
            responses: %{
              "200" => %{description: "Updated sermon report."},
              "404" => response("Report not found.", "ErrorResponse"),
              "422" => response("Invalid status.", "ErrorResponse")
            }
          },
          delete: %{
            tags: ["Admin"],
            summary: "Soft-delete sermon report",
            description:
              "Sets deleted_at; the report row and its unique user/sermon constraint remain preserved.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => %{description: "Report soft-deleted."},
              "404" => response("Report not found.", "ErrorResponse")
            }
          }
        },
        "/api/v1/legal/terms" => %{
          get: %{
            tags: ["Legal"],
            summary: "Get terms and agreement",
            description:
              "Returns the current Terms & Agreement document as Markdown. This endpoint is public and does not require authentication.",
            responses: %{
              "200" => response("Terms & Agreement document.", "LegalDocumentResponse"),
              "500" => response("The document is currently unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/legal/privacy" => %{
          get: %{
            tags: ["Legal"],
            summary: "Get privacy policy",
            description:
              "Returns the current Privacy Policy document as Markdown. This endpoint is public and does not require authentication.",
            responses: %{
              "200" => response("Privacy Policy document.", "LegalDocumentResponse"),
              "500" => response("The document is currently unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermons" => %{
          get:
            catalogue_operation(
              "Sermons",
              "List sermons",
              "Returns published sermons to anonymous callers and ordinary users. Administrators with a valid bearer token can retrieve all sermons. Supports optional title/description search, filters, sorting and pagination. Set shuffle=true for a speaker-diversified ordering intended for homepage discovery: matching sermons are grouped by speaker, speaker groups are randomised, and results are interleaved so one speaker does not dominate the first items. The newest sermons from each speaker retain their relative order. Omit shuffle or set it to false to preserve the normal chronological catalogue ordering. Shuffle is applied after the existing filters and before limit/page selection. The status query parameter is available only to administrators and accepts published, draft, or scheduled; omitting it returns all publication statuses for administrators. Supplying status as an anonymous or ordinary user returns a validation error. Omit search_in[] to search both title and description; when supplied, every value must be title or description. search and language must be strings. category_id and speaker_id must be UUIDs. sort accepts newest or oldest. shuffle accepts true or false. page must be a positive integer; limit must be between 1 and 100. The scripture filter accepts a book, chapter, verse, or verse range, such as Romans, Romans 8, Romans 8:28, or Romans 8:28-30. Chapter and verse numbers must be positive, and the ending verse cannot precede the starting verse.",
              [
                "search",
                "search_in[]",
                "category_id",
                "speaker_id",
                "scripture",
                "language",
                "status",
                "sort",
                "shuffle",
                "page",
                "limit"
              ],
              "SermonListResponse"
            )
            |> Map.put(:security, [%{}, %{BearerAuth: []}])
        },
        "/api/v1/sermons/{id}" => %{
          get: %{
            tags: ["Sermons"],
            summary: "Get sermon",
            description:
              "Public endpoint. Anonymous callers and ordinary users can retrieve published sermons. Administrators supplying a valid bearer token can retrieve any sermon, including drafts and scheduled sermons. Missing, invalid, expired, or revoked tokens are treated as anonymous.",
            security: [%{}, %{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("Published sermon details.", "SermonResponse"),
              "404" => response("Sermon not found.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermons/{id}/audio" => %{
          get: %{
            tags: ["Sermons"],
            summary: "Play sermon audio",
            description:
              "Public endpoint. Anonymous callers and ordinary users can play published sermons. Administrators supplying a valid bearer token can retrieve audio for any sermon, including drafts and scheduled sermons. Missing, invalid, expired, or revoked tokens are treated as anonymous. Returns a short-lived presigned URL; the browser streams directly from the configured private object-storage provider.",
            security: [%{}, %{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => %{
                description: "A temporary audio URL and its expiration timestamp.",
                content: %{
                  "application/json" => %{
                    schema:
                      object_schema(
                        %{
                          success: %{type: "boolean", enum: [true]},
                          data:
                            object_schema(
                              %{
                                url: %{type: "string", format: "uri"},
                                expiresAt: %{type: ["string", "null"], format: "date-time"}
                              },
                              ["url"]
                            )
                        },
                        ["success", "data"]
                      )
                  }
                }
              },
              "404" => response("Sermon or audio not found.", "ErrorResponse"),
              "503" => response("Audio storage is unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermons/{id}/thumbnail" => %{
          get: %{
            tags: ["Sermons"],
            summary: "Retrieve sermon thumbnail",
            description:
              "Public endpoint. Anonymous callers and ordinary users can retrieve thumbnails for published sermons. Administrators supplying a valid bearer token can retrieve thumbnails for any sermon, including drafts and scheduled sermons. Missing, invalid, expired, or revoked tokens are treated as anonymous. Returns the original HTTP(S) URL when the thumbnail is externally hosted, or a short-lived presigned URL when it is stored in the configured private object-storage provider.",
            security: [%{}, %{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => %{
                description:
                  "The thumbnail URL and its expiration timestamp. expiresAt is null for an existing external URL.",
                content: %{
                  "application/json" => %{
                    schema:
                      object_schema(
                        %{
                          success: %{type: "boolean", enum: [true]},
                          data:
                            object_schema(
                              %{
                                url: %{type: "string", format: "uri"},
                                expiresAt: %{type: ["string", "null"], format: "date-time"}
                              },
                              ["url"]
                            )
                        },
                        ["success", "data"]
                      )
                  }
                }
              },
              "404" => response("Sermon or thumbnail not found.", "ErrorResponse"),
              "503" => response("Thumbnail storage is unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/sermons/{id}" => %{
          patch: %{
            tags: ["Admin"],
            summary: "Update a sermon",
            description:
              "Updates one sermon. Only supplied fields are changed. category_ids and scriptures replace the sermon’s current associations when supplied. When scriptures are supplied, the response includes scriptureValidation with verified, invalid, or unverified results. Scripture references are checked on a best-effort basis and never block the update when invalid or when the Bible API is unavailable. publication accepts draft, published, or scheduled; scheduled requires a future published_at timestamp. Audio and thumbnail replacement are handled separately from metadata updates.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema:
                    object_schema(
                      %{
                        title: %{type: "string", maxLength: 200},
                        description: %{type: "string", maxLength: 1000},
                        source: %{type: "string"},
                        language: %{type: "string"},
                        speaker_id: %{type: "string", format: "uuid"},
                        duration_seconds: %{type: "integer", minimum: 1},
                        category_ids: %{
                          type: "array",
                          minItems: 1,
                          items: %{type: "string", format: "uuid"}
                        },
                        scriptures: %{
                          type: "array",
                          items:
                            object_schema(
                              %{
                                book: %{type: "string"},
                                chapter: %{type: "integer", minimum: 1},
                                start_verse: %{type: "integer", minimum: 1},
                                end_verse: %{type: "integer", minimum: 1}
                              },
                              ["book", "chapter", "start_verse", "end_verse"]
                            )
                        },
                        publication: %{type: "string", enum: ["draft", "published", "scheduled"]},
                        published_at: %{type: "string", format: "date-time"}
                      },
                      []
                    )
                }
              }
            },
            responses: %{
              "200" => response("Updated sermon.", "SermonResponse"),
              "404" => response("Sermon not found.", "ErrorResponse"),
              "422" =>
                response(
                  "Validation errors identify only the fields that are missing or invalid in details.fields. PATCH requests validate supplied fields only; omitted fields remain unchanged. A scripture reference that is not recognized does not produce this response.",
                  "ErrorResponse"
                ),
            }
          }
        },
        "/api/v1/admin/sermons/bulk" => %{
          delete: %{
            tags: ["Admin"],
            summary: "Delete multiple sermons",
            description:
              "Deletes all requested sermons in one database transaction. Duplicate IDs are deduplicated. If any unique ID does not exist or the transaction fails, no sermon records are deleted. Tigris audio and thumbnail objects are removed asynchronously by an Oban worker after the transaction commits.",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema:
                    object_schema(
                      %{
                        sermon_ids: %{
                          type: "array",
                          minItems: 1,
                          items: %{type: "string", format: "uuid"}
                        }
                      },
                      ["sermon_ids"]
                    ),
                  example: %{
                    sermon_ids: [
                      "11111111-1111-4111-8111-111111111111",
                      "22222222-2222-4222-8222-222222222222"
                    ]
                  }
                }
              }
            },
            responses: %{
              "200" => response("Deleted sermon count and IDs.", "BulkSermonDeleteResponse"),
              "404" =>
                response(
                  "One or more sermons were not found; nothing was deleted.",
                  "ErrorResponse"
                ),
              "422" => response("Invalid sermon IDs.", "ErrorResponse"),
              "503" =>
                response(
                  "Storage cleanup could not be scheduled; nothing was deleted.",
                  "ErrorResponse"
                )
            }
          }
        },
        "/api/v1/admin/sermons/uploads" => %{
          post: %{
            tags: ["Admin"],
            summary: "Initialize a standalone sermon upload",
            description:
              "Initializes one sermon upload without creating an upload batch. Language and speaker are shared metadata; categories are supplied on the sermon itself as one or more existing UUIDs. Catalogue records are created separately. The sermon requires a non-empty description, at least one category, and at least one scripture reference. Scripture validation is advisory: the upload is initialized even when a reference is invalid or the Bible API is unavailable. The response reports each reference as verified, invalid, or unverified. Source is optional. Audio is required; thumbnail is optional. Publication is per sermon. Scheduled date and time are interpreted as UTC.",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  example: %{
                    metadata: %{
                      language: "English",
                      speaker: "11111111-1111-4111-8111-111111111111"
                    },
                    sermon: %{
                      title: "Walking by Faith",
                      description: "A teaching on trusting God through uncertainty.",
                      source: "Sunday Service",
                      categories: ["22222222-2222-4222-8222-222222222222"],
                      audio: %{
                        filename: "walking-by-faith.mp3",
                        content_type: "audio/mpeg",
                        size: 150_000_000,
                        duration: 1800
                      },
                      scriptures: [%{book: "Hebrews", chapter: 11, start_verse: 1, end_verse: 1}],
                      publication: "draft"
                    }
                  },
                  schema: %{
                    type: "object",
                    required: ["metadata", "sermon"],
                    properties: %{
                      metadata: %{
                      type: "object",
                      required: ["language", "speaker"],
                      properties: %{
                        language: %{type: "string", minLength: 1},
                        speaker: %{
                          type: "string",
                          format: "uuid",
                          description: "ID of an existing speaker."
                        }
                      }
                    },
                      sermon: %{
                        type: "object",
                        required: [
                          "title",
                          "description",
                          "categories",
                          "audio",
                          "scriptures",
                          "publication"
                        ],
                        properties: %{
                          title: %{type: "string", maxLength: 200},
                          description: %{type: "string", minLength: 1, maxLength: 1000},
                          source: %{type: "string"},
                          categories: %{
                            type: "array",
                            minItems: 1,
                            uniqueItems: true,
                            description:
                              "One or more existing category UUIDs assigned to this sermon.",
                            items: %{type: "string", format: "uuid"}
                          },
                          audio: %{type: "object"},
                          thumbnail: %{type: "object"},
                          scriptures: %{type: "array", minItems: 1},
                          publication: %{
                            type: "string",
                            enum: ["draft", "scheduled", "published"]
                          },
                          scheduled_date: %{type: "string", format: "date"},
                          scheduled_time: %{type: "string"}
                        }
                      }
                    }
                  }
                }
              }
            },
            responses: %{
              "201" => %{
                description: "Standalone upload initialized. Scripture validation is advisory and is reported per reference.",
                content: %{
                  "application/json" => %{
                    examples: %{
                      verified_scripture: %{
                        summary: "A recognized scripture reference",
                        value: %{
                          success: true,
                          data: %{
                            uploadId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
                            files: %{uploadId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"},
                            scriptureValidation: [
                              %{
                                reference: %{book: "Hebrews", chapter: 11, startVerse: 1, endVerse: 1},
                                status: "verified",
                                message: "Scripture reference verified successfully."
                              }
                            ]
                          }
                        }
                      },
                      invalid_book: %{
                        summary: "An unrecognized book name does not block initialization",
                        value: %{
                          success: true,
                          data: %{
                            uploadId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
                            files: %{uploadId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"},
                            scriptureValidation: [
                              %{
                                reference: %{book: "Johan", chapter: 3, startVerse: 16, endVerse: 16},
                                status: "invalid",
                                message: "The scripture reference was not recognized."
                              }
                            ]
                          }
                        }
                      },
                      invalid_verse: %{
                        summary: "A verse that does not exist does not block initialization",
                        value: %{
                          success: true,
                          data: %{
                            uploadId: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
                            files: %{uploadId: "cccccccc-cccc-4ccc-8ccc-cccccccccccc"},
                            scriptureValidation: [
                              %{
                                reference: %{book: "John", chapter: 3, startVerse: 999, endVerse: 999},
                                status: "invalid",
                                message: "The scripture reference was not recognized."
                              }
                            ]
                          }
                        }
                      },
                      bible_api_unavailable: %{
                        summary: "An unavailable Bible API does not block initialization",
                        value: %{
                          success: true,
                          data: %{
                            uploadId: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
                            files: %{uploadId: "dddddddd-dddd-4ddd-8ddd-dddddddddddd"},
                            scriptureValidation: [
                              %{
                                reference: %{book: "John", chapter: 3, startVerse: 16, endVerse: 16},
                                status: "unverified",
                                message: "Scripture validation could not be completed."
                              }
                            ]
                          }
                        }
                      }
                    }
                  }
                }
              },
              "422" =>
                response(
                  "Validation errors identify only the missing or invalid fields in details.fields. Categories are validated at sermon.categories; language and speaker are shared metadata.",
                  "ErrorResponse"
                ),
              "503" => response("Object storage or another upload dependency is unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/sermons/uploads/{upload_id}/audio" => %{
          post:
            standalone_multipart_upload_operation(
              "Upload standalone sermon audio",
              "Uploads the declared audio file for a standalone sermon. Maximum file size: 150 MB (157,286,400 bytes).",
              157_286_400
            )
        },
        "/api/v1/admin/sermons/uploads/{upload_id}/thumbnail" => %{
          post:
            standalone_multipart_upload_operation(
              "Upload standalone sermon thumbnail",
              "Uploads the optional declared thumbnail. Maximum file size: 5 MB (5,242,880 bytes).",
              5_242_880
            )
        },
        "/api/v1/admin/sermons/uploads/{upload_id}/finalize" => %{
          post: %{
            tags: ["Admin"],
            summary: "Finalize standalone sermon upload",
            description:
              "Verifies the uploaded audio and optional thumbnail in object storage and enqueues one sermon creation job.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{
                name: "upload_id",
                in: "path",
                required: true,
                schema: %{type: "string", format: "uuid"}
              }
            ],
            responses: %{
              "202" => %{description: "Standalone sermon queued for processing."},
              "404" => response("Standalone upload not found.", "ErrorResponse"),
              "409" =>
                response("One or more declared files have not been uploaded.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/sermon-upload-batches" => %{
          post: %{
            tags: ["Admin"],
            summary: "Initialize sermon upload batch",
            description:
              "Creates 1–5 pending sermon uploads. Language and an existing speaker UUID are supplied once in shared metadata. Each sermon supplies its own one or more existing category UUIDs; categories are not shared across the batch. Speaker and category creation are separate catalogue operations; inline creation is not supported. Each sermon requires its own title, non-empty description, at least one category, at least one scripture reference, audio declaration, and publication status. Scripture validation is advisory and does not block initialization: each reference is reported as verified, invalid, or unverified. Source is optional and supplied independently per sermon. For scheduled sermons, scheduled_date and scheduled_time are interpreted as UTC and must describe a future time. Send each actual audio file and optional thumbnail as multipart/form-data to its upload endpoint, then finalize the batch. Audio formats: MP3, M4A and WAV (maximum 150 MB / 157,286,400 bytes per file). Thumbnail formats: JPEG, PNG and WebP (maximum 5 MB / 5,242,880 bytes per file).",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  examples: %{
                    per_sermon_categories_and_publication: %{
                      summary:
                        "One shared speaker, with independent categories and publication status per sermon.",
                      value: %{
                        metadata: %{
                          language: "English",
                          speaker: "11111111-1111-4111-8111-111111111111"
                        },
                        sermons: [
                          %{
                            title: "Walking by Faith",
                            description: "A teaching on trusting God through uncertainty.",
                            source: "Sunday Service",
                            categories: ["22222222-2222-4222-8222-222222222222"],
                            audio: %{
                              filename: "walking-by-faith.mp3",
                              content_type: "audio/mpeg",
                              size: 150_000_000,
                              duration: 1800
                            },
                            scriptures: [
                              %{book: "Hebrews", chapter: 11, start_verse: 1, end_verse: 1}
                            ],
                            publication: "draft"
                          },
                          %{
                            title: "Love",
                            description: "A sermon about the biblical meaning of love.",
                            categories: ["33333333-3333-4333-8333-333333333333"],
                            audio: %{
                              filename: "love.mp3",
                              content_type: "audio/mpeg",
                              size: 10_000_000,
                              duration: 2400
                            },
                            scriptures: [
                              %{book: "John", chapter: 15, start_verse: 1, end_verse: 1}
                            ],
                            publication: "scheduled",
                            scheduled_date: "2026-12-25",
                            scheduled_time: "04:00 PM"
                          },
                          %{
                            title: "Grace Abounds",
                            description: "An exploration of God's abundant grace.",
                            categories: ["22222222-2222-4222-8222-222222222222"],
                            audio: %{
                              filename: "grace.mp3",
                              content_type: "audio/mpeg",
                              size: 10_000_000,
                              duration: 2100
                            },
                            scriptures: [
                              %{book: "Romans", chapter: 5, start_verse: 1, end_verse: 2}
                            ],
                            publication: "published"
                          }
                        ]
                      }
                    }
                  },
                  schema: %{
                    type: "object",
                    required: ["metadata", "sermons"],
                    properties: %{
                      metadata: %{
                        type: "object",
                        required: ["language", "speaker"],
                        properties: %{
                          language: %{type: "string", minLength: 1},
                          speaker: %{
                            type: "string",
                            format: "uuid",
                            description: "ID of an existing speaker. Create speakers separately."
                          },
                        }
                      },
                      sermons: %{
                        type: "array",
                        minItems: 1,
                        maxItems: 5,
                        items: %{
                          type: "object",
                          required: [
                            "title",
                            "description",
                            "categories",
                            "audio",
                            "scriptures",
                            "publication"
                          ],
                          properties: %{
                            title: %{type: "string", maxLength: 200},
                            description: %{
                              type: "string",
                              minLength: 1,
                              maxLength: 1000,
                              description: "Required sermon-specific description."
                            },
                            source: %{
                              type: "string",
                              description: "Optional source or origin of this sermon."
                            },
                            categories: %{
                              type: "array",
                              minItems: 1,
                              uniqueItems: true,
                              description:
                                "One or more existing category UUIDs assigned only to this sermon.",
                              items: %{
                                type: "string",
                                format: "uuid",
                                description: "Create categories separately."
                              }
                            },
                            scriptures: %{
                              type: "array",
                              minItems: 1,
                              description:
                                "At least one scripture reference is required for every sermon. References are validated on a best-effort basis; invalid references and Bible API outages do not block upload initialization. Each result is returned as verified, invalid, or unverified.",
                              items: %{
                                type: "object",
                                required: ["book", "chapter", "start_verse", "end_verse"],
                                properties: %{
                                  book: %{type: "string"},
                                  chapter: %{type: "integer", minimum: 1},
                                  start_verse: %{type: "integer", minimum: 1},
                                  end_verse: %{type: "integer", minimum: 1}
                                }
                              }
                            },
                            publication: %{
                              type: "string",
                              enum: ["draft", "scheduled", "published"]
                            },
                            scheduled_date: %{
                              type: "string",
                              format: "date",
                              description:
                                "Required for scheduled publication; interpreted as UTC."
                            },
                            scheduled_time: %{
                              type: "string",
                              pattern: "^(0[1-9]|1[0-2]):[0-5][0-9] (AM|PM)$",
                              description:
                                "Required for scheduled publication; 12-hour time in UTC, e.g. 04:00 PM."
                            },
                            audio: %{
                              type: "object",
                              required: ["filename", "content_type", "size", "duration"],
                              properties: %{
                                filename: %{type: "string"},
                                content_type: %{
                                  type: "string",
                                  enum: ["audio/mpeg", "audio/mp4", "audio/wav"]
                                },
                                size: %{
                                  type: "integer",
                                  minimum: 1,
                                  maximum: 157_286_400,
                                  description:
                                    "Audio file size in bytes; maximum 150 MB (157,286,400 bytes)."
                                },
                                duration: %{
                                  type: "integer",
                                  minimum: 1,
                                  description: "Audio duration in seconds."
                                }
                              }
                            },
                            thumbnail: %{
                              type: "object",
                              required: ["filename", "content_type", "size"],
                              properties: %{
                                filename: %{type: "string"},
                                content_type: %{
                                  type: "string",
                                  enum: ["image/jpeg", "image/png", "image/webp"]
                                },
                                size: %{
                                  type: "integer",
                                  minimum: 1,
                                  maximum: 5_242_880,
                                  description:
                                    "Thumbnail file size in bytes; maximum 5 MB (5,242,880 bytes)."
                                }
                              }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            },
            responses: %{
              "201" => %{
                description: "Batch initialized with upload IDs and per-reference scripture validation results.",
                content: %{
                  "application/json" => %{
                    example: %{
                      success: true,
                      data: %{
                        batch: %{
                          id: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
                          status: "pending",
                          totalCount: 2,
                          completedCount: 0,
                          failedCount: 0
                        },
                        uploads: [
                          %{
                            uploadId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
                            files: %{uploadId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"},
                            scriptureValidation: [
                              %{
                                reference: %{book: "Johan", chapter: 3, startVerse: 16, endVerse: 16},
                                status: "invalid",
                                message: "The scripture reference was not recognized."
                              }
                            ]
                          },
                          %{
                            uploadId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
                            files: %{uploadId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"},
                            scriptureValidation: [
                              %{
                                reference: %{book: "John", chapter: 3, startVerse: 16, endVerse: 16},
                                status: "unverified",
                                message: "Scripture validation could not be completed."
                              }
                            ]
                          }
                        ]
                      }
                    }
                  }
                }
              },
              "422" =>
                response(
                  "Validation errors identify only the missing or invalid fields in details.fields. Batch sermon errors use paths such as sermons[0].title and sermons[0].categories; shared metadata errors use paths such as metadata.language.",
                  "ErrorResponse"
                ),
              "503" => response("Object storage or another upload dependency is unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/sermon-upload-batches/{batch_id}/sermons/{upload_id}/audio" => %{
          post:
            multipart_upload_operation(
              "Upload sermon audio",
              "Uploads an MP3, M4A or WAV file through Phoenix to the configured object-storage provider. Maximum file size: 150 MB (157,286,400 bytes).",
              157_286_400
            )
        },
        "/api/v1/admin/sermon-upload-batches/{batch_id}/sermons/{upload_id}/thumbnail" => %{
          post:
            multipart_upload_operation(
              "Upload sermon thumbnail",
              "Uploads an optional JPEG, PNG or WebP thumbnail through Phoenix to the configured object-storage provider. Maximum file size: 5 MB (5,242,880 bytes).",
              5_242_880
            )
        },
        "/api/v1/admin/sermon-upload-batches/{id}/finalize" => %{
          post: %{
            tags: ["Admin"],
            summary: "Finalize sermon upload batch",
            description:
              "Verifies uploaded objects in Tigris and enqueues one independent Oban job per sermon upload.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "202" => %{description: "Batch queued for background processing."},
              "404" => response("Batch not found.", "ErrorResponse"),
              "409" => response("One or more uploads are incomplete.", "ErrorResponse")
            }
          }
        },
        "/api/v1/categories/{category_id}/sermon-count" => %{
          get: %{
            tags: ["Categories"],
            summary: "Count sermons in a category",
            description:
              "Returns the number of sermons associated with the category. Anonymous callers and ordinary authenticated users count published sermons only. Administrators with a valid bearer token count all sermons, including drafts and scheduled sermons.",
            parameters: [
              %{
                name: "category_id",
                in: "path",
                required: true,
                schema: %{type: :string, format: :uuid}
              }
            ],
            responses: %{
              "200" => %{
                description: "Sermon count.",
                content: %{
                  "application/json" => %{
                    schema: %{
                      type: :object,
                      properties: %{
                        success: %{type: :boolean},
                        data: %{
                          type: :object,
                          properties: %{
                            category_id: %{type: :string, format: :uuid},
                            sermon_count: %{type: :integer, example: 12}
                          }
                        }
                      }
                    }
                  }
                }
              },
              "404" => response("Category not found.", "ErrorResponse"),
              "422" => response("Invalid category UUID.", "ErrorResponse")
            }
          }
        },
        "/api/v1/categories" => %{
          get:
            catalogue_operation(
              "Categories",
              "List categories",
              "Searches categories by name and returns paginated results.",
              ["search", "page", "limit"],
              "CategoryListResponse"
            )
        },
        "/api/v1/speakers" => %{
          get:
            catalogue_operation(
              "Speakers",
              "List speakers",
              "Searches speakers by name and returns paginated results.",
              ["search", "page", "limit"],
              "SpeakerListResponse"
            )
        },
        "/api/v1/admin/categories" => %{
          post:
            catalogue_write_operation(
              "Categories",
              "Create category",
              "CategoryInput",
              "CategoryResourceResponse"
            )
        },
        "/api/v1/admin/categories/{id}" => %{
          patch:
            catalogue_write_operation(
              "Categories",
              "Update category",
              "CategoryPatchInput",
              "CategoryResourceResponse",
              true
            ),
          delete: catalogue_delete_operation("Categories", "Delete category")
        },
        "/api/v1/admin/speakers" => %{
          post:
            catalogue_write_operation(
              "Speakers",
              "Create speaker",
              "SpeakerInput",
              "SpeakerResourceResponse"
            )
        },
        "/api/v1/admin/speakers/{id}" => %{
          patch:
            catalogue_write_operation(
              "Speakers",
              "Update speaker",
              "SpeakerPatchInput",
              "SpeakerResourceResponse",
              true
            ),
          delete: catalogue_delete_operation("Speakers", "Delete speaker")
        },
        "/api/v1/sermons/{id}/progress" => %{
          get: %{
            tags: ["Sermons"],
            summary: "Get sermon playback progress",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" =>
                response(
                  "Playback progress, or null when no progress has been saved.",
                  "ProgressResponse"
                ),
              "401" => response("Authentication required.", "ErrorResponse"),
              "404" => response("Sermon not found.", "ErrorResponse")
            }
          },
          put: %{
            tags: ["Sermons"],
            summary: "Save sermon playback progress",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            requestBody: %{
              required: true,
              content: %{"application/json" => %{schema: ref_schema("ProgressRequest")}}
            },
            responses: %{
              "200" => response("Playback progress saved.", "ProgressResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "404" => response("Sermon not found.", "ErrorResponse"),
              "422" => response("Invalid playback position.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermons/{id}/note" => %{
          get: %{
            tags: ["Sermons"],
            summary: "Get the authenticated user's sermon note",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("The user's note, or null when no note exists.", "NoteResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "404" => response("Sermon not found.", "ErrorResponse")
            }
          },
          patch: %{
            tags: ["Sermons"],
            summary: "Create or update the authenticated user's sermon note",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            requestBody: %{
              required: true,
              content: %{"application/json" => %{schema: ref_schema("NoteRequest")}}
            },
            responses: %{
              "200" => response("Sermon note saved.", "NoteResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "404" => response("Sermon not found.", "ErrorResponse"),
              "422" => response("Invalid note content.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermons/{id}/bookmark" => %{
          post: %{
            tags: ["Sermons"],
            summary: "Bookmark a sermon",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "201" => response("Sermon bookmarked.", "MessageResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "404" => response("Sermon not found.", "ErrorResponse")
            }
          },
          delete: %{
            tags: ["Sermons"],
            summary: "Remove a sermon bookmark",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("Bookmark removed.", "MessageResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "404" => response("Bookmark not found.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermon-bookmarks" => %{
          get:
            catalogue_operation(
              "Sermons",
              "List bookmarked sermons",
              "Returns the authenticated user's bookmarked published sermons. Supports the same search, filters, sorting, and pagination as the public sermon catalogue, including the same query parameter validation.",
              [
                "search",
                "search_in[]",
                "category_id",
                "speaker_id",
                "scripture",
                "language",
                "sort",
                "page",
                "limit"
              ],
              "SermonListResponse"
            )
            |> Map.put(:security, [%{BearerAuth: []}])
        },
        "/api/v1/admin/users" => %{
          get: %{
            tags: ["Admin"],
            summary: "List listener accounts",
            description:
              "Lists non-administrator listener accounts. Supports case-insensitive name/email search, status filtering, and pagination. Counts reflect the current search and are returned for all, verified, unverified, and deactivated listeners.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "search", in: "query", schema: %{type: "string"}},
              %{
                name: "status",
                in: "query",
                schema: %{
                  type: "string",
                  enum: ["all", "verified", "unverified", "deactivated"],
                  default: "all"
                }
              },
              %{name: "page", in: "query", schema: %{type: "integer", minimum: 1, default: 1}},
              %{
                name: "page_size",
                in: "query",
                schema: %{type: "integer", minimum: 1, maximum: 50, default: 10}
              }
            ],
            responses: %{
              "200" => response("Paginated listener accounts and status counts.", "AdminUserListResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "422" => response("Invalid search, status, or pagination parameters.", "ValidationError")
            }
          }
        },
        "/api/v1/admin/users/{id}" => %{
          get: %{
            tags: ["Admin"],
            summary: "Get listener account details",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("Listener account details and activity summary.", "AdminUserResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "404" => response("Listener not found.", "ErrorResponse"),
              "422" => response("Invalid listener UUID.", "ValidationError")
            }
          }
        },
        "/api/v1/admin/users/{id}/resend-verification" => %{
          post: %{
            tags: ["Admin"],
            summary: "Resend listener verification email",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("Verification email sent.", "AdminUserActionResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "404" => response("Listener not found.", "ErrorResponse"),
              "409" => response("Email is already verified or account is deactivated.", "ErrorResponse"),
              "422" => response("Invalid listener UUID.", "ValidationError"),
              "429" => response("Verification resend cooldown is active.", "ErrorResponse"),
              "503" => response("Email delivery is temporarily unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/users/{id}/logout-all" => %{
          post: %{
            tags: ["Admin"],
            summary: "Sign listener out on all devices",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("All active listener sessions have been revoked.", "AdminUserActionResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "404" => response("Listener not found.", "ErrorResponse"),
              "422" => response("Invalid listener UUID.", "ValidationError")
            }
          }
        },
        "/api/v1/admin/users/{id}/deactivate" => %{
          post: %{
            tags: ["Admin"],
            summary: "Deactivate listener account",
            description:
              "Deactivates a listener and revokes all active sessions. Administrator accounts are protected from this operation.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("Listener account deactivated.", "AdminUserActionResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "404" => response("Listener not found.", "ErrorResponse"),
              "409" => response("Administrator accounts cannot be deactivated here.", "ErrorResponse"),
              "422" => response("Invalid listener UUID.", "ValidationError")
            }
          }
        },
        "/api/v1/admin/users/{id}/reactivate" => %{
          post: %{
            tags: ["Admin"],
            summary: "Reactivate listener account",
            description:
              "Reactivates a previously deactivated listener account. Existing sessions are not restored; the listener must sign in again. Administrator accounts are protected from this operation. Email verification status is preserved.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            responses: %{
              "200" => response("Listener account reactivated or already active.", "AdminUserActionResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "404" => response("Listener not found.", "ErrorResponse"),
              "409" => response("Administrator accounts cannot be reactivated here.", "ErrorResponse"),
              "422" => response("Invalid listener UUID.", "ValidationError")
            }
          }
        },
        "/api/v1/admin/dashboard/overview" => %{
          get: %{
            tags: ["Admin"],
            summary: "Get dashboard overview",
            description:
              "Returns published sermon count, category count, qualifying plays this week, and new listener registrations this week. A play qualifies after at least 30 listened seconds.",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => response("Dashboard summary metrics.", "DashboardOverviewResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/dashboard/listening-activity" => %{
          get: %{
            tags: ["Admin"],
            summary: "Get listening activity",
            description:
              "Returns daily plays, listening minutes, and completion rate for this week or the last 30 days. A play qualifies after at least 30 listened seconds.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{
                name: "period",
                in: "query",
                required: false,
                schema: %{
                  type: "string",
                  enum: ["this_week", "last_30_days"],
                  default: "this_week"
                }
              }
            ],
            responses: %{
              "200" => response("Listening activity aggregates.", "ListeningActivityResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse"),
              "422" => response("Invalid period.", "ErrorResponse")
            }
          }
        },
        "/api/v1/sermons/{id}/playback-sessions" => %{
          post: %{
            tags: ["Sermons"],
            summary: "Record playback session analytics",
            description:
              "Queues listening intervals in an in-memory buffer and persists accumulated session data periodically (60 seconds by default). Send listened_segments as half-open [start_seconds, end_seconds] intervals representing audio actually played. The backend identifies the listener from the access token and finds their unfinished session for this sermon, creating a new session when none exists or the previous one is completed. The frontend does not generate or submit a session_id. The backend merges overlapping and adjacent intervals, calculates unique audio coverage, and marks the session completed once coverage reaches 90% of the sermon duration. Seeking alone does not count. Set flush=true on a final player-exit/completion update to request an immediate flush; this is only a flush hint and does not mark the session completed. Only currently published sermons are accepted when flushed.",
            security: [%{BearerAuth: []}],
            parameters: [
              %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
            ],
            requestBody: %{
              required: true,
              content: %{"application/json" => %{schema: ref_schema("PlaybackSessionRequest")}}
            },
            responses: %{
              "202" =>
                response(
                  "Playback analytics accepted into the buffer, or flushed when requested.",
                  "PlaybackSessionBufferedResponse"
                ),
              "401" => response("Authentication required.", "ErrorResponse"),
              "404" => response("Published sermon not found.", "ErrorResponse"),
              "422" => response("Invalid playback session payload.", "ErrorResponse")
            }
          }
        },
        "/api/v1/health" => %{
          get: %{
            tags: ["Health"],
            summary: "Check API readiness",
            description:
              "Checks whether the application can serve requests by verifying that PostgreSQL responds to a lightweight query. Returns 503 when the database is unavailable.",
            responses: %{
              "200" => response("The API and its database are healthy.", "HealthResponse"),
              "503" => response("A required dependency is unavailable.", "ErrorResponse")
            }
          }
        },
        "/api/v1/health/live" => %{
          get: %{
            tags: ["Health"],
            summary: "Check API liveness",
            description:
              "Checks whether the application process is responsive. This check does not depend on PostgreSQL.",
            responses: %{
              "200" => response("The application is alive.", "HealthResponse")
            }
          }
        },
        "/api/v1/auth/signup" => %{
          post:
            operation(
              "Authentication",
              "Register an account",
              "Creates an unverified account and sends an email verification link. accepted_terms must be the boolean true. No access token is issued until the email address is verified.",
              "SignupRequest",
              %{
                "201" => response("Account created; verification email sent.", "SignupResponse"),
                "422" => response("Validation errors.", "ValidationError")
              }
            )
        },
        "/api/v1/auth/login" => %{
          post:
            operation(
              "Authentication",
              "Log in",
              "Authenticates with an email address. Unverified and deactivated accounts cannot log in.",
              "LoginRequest",
              %{
                "200" => response("Authenticated.", "SessionResponse"),
                "401" => response("Invalid credentials.", "ErrorResponse"),
                "403" => response("Email address has not been verified or the account has been deactivated.", "ErrorResponse"),
                "422" => response("Missing or invalid request fields.", "ErrorResponse")
              }
            )
        },
        "/api/v1/auth/verify-email" => %{
          post:
            operation(
              "Authentication",
              "Verify email address",
              "Consumes a single-use verification token and returns an access token after successful verification. Deactivated accounts cannot be verified or authenticated.",
              "TokenRequest",
              %{
                "200" => response("Email verified and authenticated.", "SessionResponse"),
                "422" => response("Token is invalid, expired, or missing.", "ErrorResponse")
              }
            )
        },
        "/api/v1/auth/logout" => %{
          post: %{
            tags: ["Authentication"],
            summary: "Log out current session",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => response("Current access token revoked.", "MessageResponse"),
              "401" => response("Authentication required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/auth/logout-all" => %{
          post: %{
            tags: ["Authentication"],
            summary: "Log out all sessions",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => response("All user sessions revoked.", "MessageResponse"),
              "401" => response("Authentication required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/auth/resend-verification" => %{
          post:
            operation(
              "Authentication",
              "Resend verification email",
              "Sends a new verification link when an unverified account exists. Requests are limited to one per email address per 60-second cooldown by default. The response is generic to avoid account enumeration.",
              "EmailRequest",
              %{
                "200" => response("Generic confirmation.", "MessageResponse"),
                "422" =>
                  response(
                    "Email is required and must be a valid email address.",
                    "ValidationError"
                  )
              }
            )
        },
        "/api/v1/auth/forgot-password" => %{
          post:
            operation(
              "Authentication",
              "Request password reset",
              "Sends password-reset instructions to a verified account, if one exists.",
              "EmailRequest",
              %{
                "200" => response("Generic confirmation.", "MessageResponse"),
                "422" =>
                  response(
                    "Email is required and must be a valid email address.",
                    "ValidationError"
                  )
              }
            )
        },
        "/api/v1/auth/reset-password" => %{
          post:
            operation(
              "Authentication",
              "Reset password",
              "Consumes a single-use password-reset token and updates the account password.",
              "ResetPasswordRequest",
              %{
                "200" => response("Password reset successfully.", "MessageResponse"),
                "422" =>
                  response(
                    "The token is invalid or expired, or the new password does not meet the documented password requirements. Password validation errors include field-level details.",
                    "ValidationError"
                  )
              }
            )
        },
        "/api/v1/auth/change-password" => %{
          put: %{
            tags: ["Authentication"],
            summary: "Change password",
            description:
              "Changes the authenticated user's password after verifying the current password. On success, the current session remains active and all other active sessions are revoked.",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema: ref_schema("ChangePasswordRequest")
                }
              }
            },
            responses: %{
              "200" =>
                response(
                  "Password changed; other active sessions have been revoked.",
                  "MessageResponse"
                ),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("The current password is incorrect.", "ErrorResponse"),
              "422" =>
                response(
                  "Required fields are missing or the new password is invalid.",
                  "ValidationError"
                ),
              "500" =>
                response(
                  "The password could not be changed due to an unexpected error.",
                  "ErrorResponse"
                )
            }
          }
        },
        "/api/v1/auth/me" => %{
          get: %{
            tags: ["Authentication"],
            summary: "Get current user",
            description: "Returns the authenticated user's public profile.",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => response("Current user.", "UserResponse"),
              "401" => response("Authentication required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/auth/login" => %{
          post:
            operation(
              "Admin",
              "Admin login",
              "Authenticates an existing administrator. Public user accounts cannot log in through this endpoint. Administrator accounts are provisioned outside the public signup flow.",
              "LoginRequest",
              %{
                "200" =>
                  response(
                    "Administrator authenticated and session created.",
                    "AdminSessionResponse"
                  ),
                "401" =>
                  response(
                    "Invalid email or password, or account is not an administrator.",
                    "ErrorResponse"
                  ),
                "422" => response("Missing or invalid login fields.", "ErrorResponse")
              }
            )
        },
        "/api/v1/admin/auth/forgot-password" => %{
          post:
            operation(
              "Admin",
              "Request admin password reset",
              "Requests password-reset instructions for an existing verified administrator. The response is generic and does not reveal whether an administrator account exists for the supplied email.",
              "EmailRequest",
              %{
                "200" => response("Generic password-reset confirmation.", "MessageResponse"),
                "422" => response("A valid email address is required.", "ErrorResponse")
              }
            )
        },
        "/api/v1/admin/auth/reset-password" => %{
          post:
            operation(
              "Admin",
              "Reset admin password",
              "Consumes a single-use administrator password-reset token and updates the password. Successful reset revokes the administrator's active sessions.",
              "ResetPasswordRequest",
              %{
                "200" =>
                  response("Administrator password reset successfully.", "MessageResponse"),
                "422" =>
                  response(
                    "The token is invalid or expired, or the new password does not meet the requirements.",
                    "ErrorResponse"
                  )
              }
            )
        },
        "/api/v1/admin/auth/me" => %{
          get: %{
            tags: ["Admin"],
            summary: "Get current administrator",
            description: "Returns the authenticated administrator's profile.",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => response("Current administrator.", "AdminResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/auth/logout" => %{
          post: %{
            tags: ["Admin"],
            summary: "Log out current administrator session",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => response("Current administrator session revoked.", "MessageResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/auth/logout-all" => %{
          post: %{
            tags: ["Admin"],
            summary: "Log out all administrator sessions",
            description:
              "Revokes all active sessions belonging to the authenticated administrator.",
            security: [%{BearerAuth: []}],
            responses: %{
              "200" => response("All administrator sessions revoked.", "MessageResponse"),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" => response("Administrator access required.", "ErrorResponse")
            }
          }
        },
        "/api/v1/admin/auth/change-password" => %{
          put: %{
            tags: ["Admin"],
            summary: "Change administrator password",
            description:
              "Changes the authenticated administrator's password after verifying the current password. The current session remains active and other active sessions are revoked.",
            security: [%{BearerAuth: []}],
            requestBody: %{
              required: true,
              content: %{
                "application/json" => %{
                  schema: ref_schema("ChangePasswordRequest")
                }
              }
            },
            responses: %{
              "200" =>
                response(
                  "Password changed; other active sessions have been revoked.",
                  "MessageResponse"
                ),
              "401" => response("Authentication required.", "ErrorResponse"),
              "403" =>
                response(
                  "Administrator access required or current password is incorrect.",
                  "ErrorResponse"
                ),
              "422" =>
                response(
                  "Required fields are missing or the new password is invalid.",
                  "ErrorResponse"
                ),
              "500" =>
                response(
                  "The password could not be changed due to an unexpected error.",
                  "ErrorResponse"
                )
            }
          }
        }
      },
      components: %{
        securitySchemes: %{
          BearerAuth: %{
            type: "http",
            scheme: "bearer",
            bearerFormat: "JWT"
          }
        },
        schemas: %{
          DashboardOverviewResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      published_sermons: %{type: "integer"},
                      categories: %{type: "integer"},
                      plays_this_week: %{type: "integer"},
                      new_listeners_this_week: %{type: "integer"}
                    },
                    [
                      "published_sermons",
                      "categories",
                      "plays_this_week",
                      "new_listeners_this_week"
                    ]
                  )
              },
              ["success", "data"]
            ),
          ListeningActivityResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      period: %{type: "string"},
                      metrics:
                        object_schema(
                          %{
                            total_plays: %{type: "integer"},
                            total_minutes_listened: %{type: "number"},
                            completion_rate: %{type: "number"}
                          },
                          ["total_plays", "total_minutes_listened", "completion_rate"]
                        ),
                      daily_activity: %{
                        type: "array",
                        items:
                          object_schema(
                            %{
                              date: %{type: "string", format: "date"},
                              plays: %{type: "integer"},
                              minutes_listened: %{type: "number"},
                              completion_rate: %{type: "number"}
                            },
                            ["date", "plays", "minutes_listened", "completion_rate"]
                          )
                      }
                    },
                    ["period", "metrics", "daily_activity"]
                  )
              },
              ["success", "data"]
            ),
          RecentSermonsResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: %{type: "array", items: ref_schema("SermonSummary")}
              },
              ["success", "data"]
            ),
          PlaybackSessionRequest:
            object_schema(
              %{
                listened_segments: %{
                  type: "array",
                  description:
                    "Audio intervals actually played, represented as [start_seconds, end_seconds].",
                  items: %{
                    type: "array",
                    minItems: 2,
                    maxItems: 2,
                    items: %{type: "integer", minimum: 0}
                  }
                },
                flush: %{
                  type: "boolean",
                  description:
                    "Optional hint to flush this session immediately, for example when the player exits or completes."
                }
              },
              ["listened_segments"]
            ),
          PlaybackSessionBufferedResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      status: %{type: "string", enum: ["buffered", "flushed"]},
                      session_id: %{
                        type: "string",
                        format: "uuid",
                        description:
                          "Returned when flush=true and the buffered session has been persisted."
                      },
                      listened_seconds: %{type: "integer"},
                      completed: %{type: "boolean"}
                    },
                    ["status"]
                  )
              },
              ["success", "data"]
            ),
          PlaybackSessionResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      session_id: %{type: "string", format: "uuid"},
                      listened_seconds: %{
                        type: "integer",
                        description: "Unique listened seconds after interval merging."
                      },
                      listened_segments: %{
                        type: "array",
                        items: %{type: "array", items: %{type: "integer"}}
                      },
                      completed: %{
                        type: "boolean",
                        description:
                          "True when unique listened coverage reaches 90% of sermon duration."
                      }
                    },
                    ["session_id", "listened_seconds", "listened_segments", "completed"]
                  )
              },
              ["success", "data"]
            ),
          AdminUserListResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      users: %{type: "array", items: ref_schema("AdminUser")},
                      counts:
                        object_schema(
                          %{
                            all: %{type: "integer"},
                            verified: %{type: "integer"},
                            unverified: %{type: "integer"},
                            deactivated: %{type: "integer"}
                          },
                          ["all", "verified", "unverified", "deactivated"]
                        ),
                      pagination:
                        object_schema(
                          %{
                            page: %{type: "integer"},
                            pageSize: %{type: "integer"},
                            total: %{type: "integer"},
                            totalPages: %{type: "integer"}
                          },
                          ["page", "pageSize", "total", "totalPages"]
                        )
                    },
                    ["users", "counts", "pagination"]
                  )
              },
              ["success", "data"]
            ),
          AdminUserResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: ref_schema("AdminUser")
              },
              ["success", "data"]
            ),
          AdminUserActionResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      message: %{type: "string"},
                      revokedSessions: %{type: "integer"},
                      id: %{type: "string", format: "uuid"},
                      status: %{type: "string", enum: ["deactivated"]},
                      deactivatedAt: %{type: "string", format: "date-time"}
                    },
                    ["message"]
                  )
              },
              ["success", "data"]
            ),
          AdminUser:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                fullName: string_schema("Listener's full name"),
                email: string_schema("Listener email address", format: "email"),
                emailVerified: %{type: "boolean"},
                emailVerifiedAt: %{type: ["string", "null"], format: "date-time"},
                status: %{type: "string", enum: ["verified", "unverified", "deactivated"]},
                deactivatedAt: %{type: ["string", "null"], format: "date-time"},
                joinedAt: %{type: "string", format: "date-time"},
                lastSignedInAt: %{
                  type: ["string", "null"],
                  format: "date-time",
                  description: "Creation time of the listener's most recently issued session."
                },
                lastActiveAt: %{
                  type: ["string", "null"],
                  format: "date-time",
                  description: "Last authenticated activity, updated at most once every five minutes. For accounts created before activity tracking was introduced, this falls back to the latest session creation time until the next authenticated request."
                },
                signedInDevices: %{
                  type: "integer",
                  description: "Number of currently valid sessions. The API does not retain device names."
                },
                savedSermons: %{type: "integer"}
              },
              [
                "id",
                "fullName",
                "email",
                "emailVerified",
                "emailVerifiedAt",
                "status",
                "deactivatedAt",
                "joinedAt",
                "lastSignedInAt",
                "lastActiveAt",
                "signedInDevices",
                "savedSermons"
              ]
            ),
          AdminSessionResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      admin: ref_schema("Admin"),
                      access_token: string_schema("Signed JWT access token"),
                      token_type: %{type: "string", enum: ["Bearer"]},
                      issued_at: %{type: "string", format: "date-time"}
                    },
                    ["admin", "access_token", "token_type", "issued_at"]
                  )
              },
              ["success", "data"]
            ),
          AdminResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: ref_schema("Admin")
              },
              ["success", "data"]
            ),
          Admin:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                full_name: string_schema("Administrator's full name"),
                email: string_schema("Administrator email address", format: "email"),
                email_verified: %{type: "boolean"},
                is_admin: %{type: "boolean", enum: [true]}
              },
              ["id", "full_name", "email", "email_verified", "is_admin"]
            ),
          LegalDocumentResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      title: string_schema("Document title"),
                      content: string_schema("Document content in Markdown format"),
                      contentType: string_schema("Document media type", enum: ["text/markdown"])
                    },
                    ["title", "content", "contentType"]
                  )
              },
              ["success", "data"]
            ),
          PaginationMeta:
            object_schema(
              %{
                page: %{type: "integer"},
                limit: %{type: "integer"},
                totalEntries: %{type: "integer"},
                totalPages: %{type: "integer"},
                hasNextPage: %{type: "boolean"},
                hasPrevPage: %{type: "boolean"}
              },
              ["page", "limit", "totalEntries", "totalPages", "hasNextPage", "hasPrevPage"]
            ),
          Sermon:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                title: string_schema("Sermon title"),
                slug: string_schema("Sermon slug"),
                description: string_schema("Sermon description"),
                audioUrl: string_schema("Audio resource URL"),
                thumbnailUrl: string_schema("Thumbnail URL"),
                scriptures: %{type: "array", items: ref_schema("Scripture")},
                scriptureValidation: %{
                  type: "array",
                  description:
                    "Included when scriptures are supplied in an update. Validation is advisory.",
                  items:
                    object_schema(
                      %{
                        reference: object_schema(
                          %{
                            book: %{type: "string"},
                            chapter: %{type: "integer"},
                            startVerse: %{type: "integer"},
                            endVerse: %{type: "integer"}
                          },
                          ["book", "chapter", "startVerse", "endVerse"]
                        ),
                        status: %{type: "string", enum: ["verified", "invalid", "unverified"]},
                        message: %{type: "string"}
                      },
                      ["reference", "status", "message"]
                    )
                },
                durationSeconds: %{type: ["integer", "null"]},
                language: string_schema("Language"),
                status: %{
                  type: "string",
                  enum: ["published", "draft", "scheduled"],
                  description:
                    "Publication status. Non-admin responses always return published; administrators receive the status derived from publishedAt."
                },
                publishedAt: %{type: ["string", "null"], format: "date-time"},
                speaker: ref_schema("Speaker"),
                categories: %{type: "array", items: ref_schema("Category")}
              },
              ["id", "title", "slug", "audioUrl", "status", "speaker", "categories", "scriptures"]
            ),
          Scripture:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                book: string_schema("Bible book"),
                chapter: %{type: "integer"},
                start_verse: %{type: "integer"},
                end_verse: %{type: "integer"},
                reference: string_schema("Formatted scripture reference")
              },
              ["id", "book", "chapter", "start_verse", "end_verse", "reference"]
            ),
          Category:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                name: string_schema("Category name"),
                slug: string_schema("Category slug"),
                description: string_schema("Category description")
              },
              ["id", "name", "slug"]
            ),
          Speaker:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                name: string_schema("Speaker name"),
                bio: string_schema("Speaker biography"),
                affiliation: string_schema("Speaker affiliation"),
                imageUrl: string_schema("Speaker image URL")
              },
              ["id", "name"]
            ),
          CategoryInput:
            object_schema(
              %{
                name: string_schema("Category name"),
                description: string_schema("Category description"),
                slug: string_schema("Optional category slug; generated from name when omitted")
              },
              ["name"]
            ),
          SpeakerInput:
            object_schema(
              %{
                name: string_schema("Speaker name; duplicate names are allowed"),
                bio: string_schema("Speaker biography"),
                affiliation: string_schema("Optional church, ministry, or organization"),
                imageUrl: string_schema("Speaker image URL")
              },
              ["name"]
            ),
          CategoryPatchInput:
            object_schema(
              %{
                name: string_schema("Category name"),
                description: string_schema("Category description"),
                slug: string_schema("Category slug")
              },
              []
            ),
          SpeakerPatchInput:
            object_schema(
              %{
                name: string_schema("Speaker name; duplicate names are allowed"),
                bio: string_schema("Speaker biography"),
                affiliation: string_schema("Optional church, ministry, or organization"),
                imageUrl: string_schema("Speaker image URL")
              },
              []
            ),
          SermonSummary:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                title: string_schema("Sermon title"),
                slug: string_schema("Sermon slug"),
                thumbnailUrl: string_schema("Thumbnail URL"),
                durationSeconds: %{type: ["integer", "null"]},
                status: %{
                  type: "string",
                  enum: ["published", "draft", "scheduled"],
                  description:
                    "Publication status. Non-admin responses always return published; administrators receive the status derived from publishedAt."
                },
                publishedAt: %{type: ["string", "null"], format: "date-time"},
                speaker: ref_schema("Speaker"),
                categories: %{type: "array", items: ref_schema("Category")}
              },
              ["id", "title", "slug", "status", "speaker", "categories"]
            ),
          SermonListResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: %{type: "array", items: ref_schema("SermonSummary")},
                meta: ref_schema("PaginationMeta")
              },
              ["success", "data", "meta"]
            ),
          ProgressRequest:
            object_schema(
              %{position_seconds: %{type: "integer", minimum: 0}},
              ["position_seconds"]
            ),
          ProgressResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: %{
                  oneOf: [
                    object_schema(
                      %{
                        sermonId: %{type: "string", format: "uuid"},
                        positionSeconds: %{type: "integer", minimum: 0},
                        updatedAt: %{type: "string", format: "date-time"}
                      },
                      ["sermonId", "positionSeconds", "updatedAt"]
                    ),
                    %{type: "null"}
                  ]
                }
              },
              ["success", "data"]
            ),
          NoteRequest: object_schema(%{content: %{type: "string"}}, ["content"]),
          NoteResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: %{
                  oneOf: [
                    object_schema(
                      %{
                        sermonId: %{type: "string", format: "uuid"},
                        content: %{type: "string"},
                        insertedAt: %{type: "string", format: "date-time"},
                        updatedAt: %{type: "string", format: "date-time"}
                      },
                      ["sermonId", "content", "insertedAt", "updatedAt"]
                    ),
                    %{type: "null"}
                  ]
                }
              },
              ["success", "data"]
            ),
          SermonResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: ref_schema("Sermon")
              },
              ["success", "data"]
            ),
          CategoryListResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: %{type: "array", items: ref_schema("Category")},
                meta: ref_schema("PaginationMeta")
              },
              ["success", "data", "meta"]
            ),
          SpeakerListResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: %{type: "array", items: ref_schema("Speaker")},
                meta: ref_schema("PaginationMeta")
              },
              ["success", "data", "meta"]
            ),
          CategoryResourceResponse:
            object_schema(
              %{success: %{type: "boolean", enum: [true]}, data: ref_schema("Category")},
              ["success", "data"]
            ),
          SpeakerResourceResponse:
            object_schema(
              %{success: %{type: "boolean", enum: [true]}, data: ref_schema("Speaker")},
              ["success", "data"]
            ),
          HealthResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      status: %{type: "string", enum: ["ok"]},
                      checks:
                        object_schema(
                          %{
                            application: %{type: "string", enum: ["ok"]},
                            database: %{type: "string", enum: ["ok"]}
                          },
                          ["application"]
                        )
                    },
                    ["status", "checks"]
                  )
              },
              ["success", "data"]
            ),
          SignupRequest:
            object_schema(
              %{
                full_name: string_schema("User's full name", minLength: 2, maxLength: 120),
                email: string_schema("Email address", format: "email", maxLength: 254),
                password:
                  string_schema("Password; 8 to 72 characters and no more than 72 UTF-8 bytes",
                    minLength: 8,
                    maxLength: 72
                  ),
                accepted_terms: %{
                  type: "boolean",
                  enum: [true],
                  description: "Must be true to accept the Terms and Privacy Notice."
                }
              },
              ["full_name", "email", "password", "accepted_terms"]
            ),
          SignupResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      message: string_schema("Registration confirmation message"),
                      user: ref_schema("PublicUser")
                    },
                    ["message", "user"]
                  )
              },
              ["success", "data"]
            ),
          LoginRequest:
            object_schema(
              %{
                email: string_schema("Email address", format: "email"),
                password: string_schema("Account password")
              },
              ["email", "password"]
            ),
          EmailRequest:
            object_schema(
              %{
                email: string_schema("Email address", format: "email")
              },
              ["email"]
            ),
          TokenRequest:
            object_schema(
              %{
                token: string_schema("Single-use email verification token")
              },
              ["token"]
            ),
          ResetPasswordRequest:
            object_schema(
              %{
                token: string_schema("Single-use password-reset token"),
                password:
                  string_schema(
                    "New password; 8 to 72 characters and no more than 72 UTF-8 bytes",
                    minLength: 8,
                    maxLength: 72
                  )
              },
              ["token", "password"]
            ),
          ChangePasswordRequest:
            object_schema(
              %{
                current_password: string_schema("The account's current password"),
                new_password:
                  string_schema(
                    "New password; 8 to 72 characters and no more than 72 UTF-8 bytes",
                    minLength: 8,
                    maxLength: 72
                  )
              },
              ["current_password", "new_password"]
            ),
          SessionResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      user: ref_schema("PublicUser"),
                      accessToken: string_schema("Signed JWT access token"),
                      tokenType: %{type: "string", enum: ["Bearer"]},
                      issuedAt: %{type: "string", format: "date-time"}
                    },
                    ["user", "accessToken", "tokenType", "issuedAt"]
                  )
              },
              ["success", "data"]
            ),
          UserResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data: ref_schema("PublicUser")
              },
              ["success", "data"]
            ),
          PublicUser:
            object_schema(
              %{
                id: %{type: "string", format: "uuid"},
                fullName: string_schema("User's full name"),
                email: string_schema("Email address", format: "email"),
                emailVerified: %{type: "boolean"}
              },
              ["id", "fullName", "email", "emailVerified"]
            ),
          MessageResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [true]},
                data:
                  object_schema(
                    %{
                      message: string_schema("Human-readable result message")
                    },
                    ["message"]
                  )
              },
              ["success", "data"]
            ),
          ErrorResponse:
            object_schema(
              %{
                success: %{type: "boolean", enum: [false]},
                error:
                  object_schema(
                    %{
                      code: %{type: "string"},
                      message: string_schema("Human-readable error message"),
                      details: %{
                        type: ["object", "null"],
                        description:
                          "For validation errors, contains a fields object mapping each invalid field path to an array of messages.",
                        additionalProperties: true
                      }
                    },
                    ["code", "message", "details"]
                  )
              },
              ["success", "error"]
            ),
          ValidationError: ref_schema("ErrorResponse")
        }
      }
    }
  end

  defp catalogue_write_operation(tag, summary, schema, response_schema, patch? \\ false) do
    %{
      tags: [tag],
      summary: summary,
      security: [%{BearerAuth: []}],
      requestBody: %{
        required: true,
        content: %{"application/json" => %{schema: ref_schema(schema)}}
      },
      responses: %{
        if(patch?, do: "200", else: "201") =>
          response("Catalogue record saved.", response_schema),
        "401" => response("Authentication required.", "ErrorResponse"),
        "403" => response("Administrator access required.", "ErrorResponse"),
        "422" => response("The supplied fields are invalid.", "ErrorResponse"),
        "409" => response("A conflicting catalogue record exists.", "ErrorResponse")
      }
    }
  end

  defp catalogue_delete_operation(tag, summary) do
    %{
      tags: [tag],
      summary: summary,
      security: [%{BearerAuth: []}],
      parameters: [
        %{name: "id", in: "path", required: true, schema: %{type: "string", format: "uuid"}}
      ],
      responses: %{
        "200" => %{description: "Record deleted."},
        "404" => response("Record not found.", "ErrorResponse"),
        "409" =>
          response("Record is assigned to sermons and cannot be deleted.", "ErrorResponse"),
        "401" => response("Authentication required.", "ErrorResponse"),
        "403" => response("Administrator access required.", "ErrorResponse")
      }
    }
  end

  defp catalogue_operation(tag, summary, description, parameter_names, response_schema) do
    %{
      tags: [tag],
      summary: summary,
      description: description,
      parameters:
        Enum.map(parameter_names, fn name ->
          %{
            name: name,
            in: "query",
            required: false,
            description: parameter_description(name),
            schema:
              cond do
                name == "page" ->
                  %{type: "integer", minimum: 1, default: 1}

                name == "limit" ->
                  %{type: "integer", minimum: 1, maximum: 100, default: 20}

                name == "search_in[]" ->
                  %{
                    type: "array",
                    items: %{type: "string", enum: ["title", "description"]}
                  }

                name == "sort" ->
                  %{
                    type: "string",
                    enum: ["newest", "oldest"],
                    default: "newest"
                  }

                name == "status" ->
                  %{
                    type: "string",
                    enum: ["published", "draft", "scheduled"],
                    description: "Administrator-only publication status filter."
                  }

                name == "shuffle" ->
                  %{type: "boolean", default: false}

                name in ["category_id", "speaker_id"] ->
                  %{type: "string", format: "uuid"}

                name in ["search", "language", "scripture"] ->
                  %{type: "string"}

                true ->
                  %{type: "string"}
              end,
            style: if(name == "search_in[]", do: "form", else: nil),
            explode: if(name == "search_in[]", do: true, else: nil)
          }
        end),
      responses: %{
        "200" => response("Paginated catalogue results.", response_schema),
        "422" =>
          response(
            "Invalid query parameter. The response identifies the parameter and explains its accepted format or range in error.details.fields.",
            "ValidationError"
          )
      }
    }
  end

  defp parameter_description("page"),
    do: "One-based page number. Must be a positive integer. Defaults to 1."

  defp parameter_description("limit"),
    do: "Number of records per page. Must be between 1 and 100. Defaults to 20."

  defp parameter_description("category_id"), do: "Filters by category. Must be a valid UUID."
  defp parameter_description("speaker_id"), do: "Filters by speaker. Must be a valid UUID."

  defp parameter_description("search"),
    do: "Optional text to search in the selected search_in[] fields. Must be a string."

  defp parameter_description("language"),
    do: "Filters by language using a case-insensitive partial match. Must be a string."

  defp parameter_description("status"),
    do:
      "Administrator-only filter. Accepts published, draft, or scheduled. Omit to return all statuses for administrators."

  defp parameter_description("sort") do
    "Controls sermon ordering. newest: most recently published first (default). oldest: earliest published first."
  end

  defp parameter_description("shuffle") do
    "When true, randomises speaker-group order and interleaves sermons by speaker for homepage discovery. Applied after filters and before limit/page selection. Defaults to false."
  end

  defp parameter_description("search_in[]") do
    "Fields to search. Accepts title and/or description. When omitted, both fields are searched."
  end

  defp parameter_description("scripture") do
    "Filters by scripture reference. Accepts a book, chapter, verse, or verse range, e.g. Romans, Romans 8, Romans 8:28, or Romans 8:28-30. Verse searches match overlapping stored passage ranges."
  end

  defp parameter_description(_name), do: nil

  defp operation(tag, summary, description, request_schema, responses) do
    %{
      tags: [tag],
      summary: summary,
      description: description,
      requestBody: %{
        required: true,
        content: %{
          "application/json" => %{
            schema: ref_schema(request_schema)
          }
        }
      },
      responses: responses
    }
  end

  defp standalone_multipart_upload_operation(summary, description, max_size) do
    %{
      tags: ["Admin"],
      summary: summary,
      description: description,
      security: [%{BearerAuth: []}],
      parameters: [
        %{
          name: "upload_id",
          in: "path",
          required: true,
          schema: %{type: "string", format: "uuid"}
        }
      ],
      requestBody: %{
        required: true,
        content: %{
          "multipart/form-data" => %{
            schema: %{
              type: "object",
              required: ["file"],
              properties: %{
                file: %{
                  type: "string",
                  format: "binary",
                  description:
                    "Maximum file size: #{div(max_size, 1_048_576)} MB (#{max_size} bytes)."
                }
              }
            }
          }
        }
      },
      responses: %{
        "200" => %{description: "File uploaded successfully."},
        "404" => response("Standalone upload not found.", "ErrorResponse"),
        "422" => response("Invalid file upload.", "ErrorResponse")
      }
    }
  end

  defp multipart_upload_operation(summary, description, max_size) do
    %{
      tags: ["Admin"],
      summary: summary,
      description: description,
      security: [%{BearerAuth: []}],
      parameters: [
        %{
          name: "batch_id",
          in: "path",
          required: true,
          schema: %{type: "string", format: "uuid"}
        },
        %{
          name: "upload_id",
          in: "path",
          required: true,
          schema: %{type: "string", format: "uuid"}
        }
      ],
      requestBody: %{
        required: true,
        content: %{
          "multipart/form-data" => %{
            schema: %{
              type: "object",
              required: ["file"],
              properties: %{
                file: %{
                  type: "string",
                  format: "binary",
                  description:
                    "Maximum file size: #{div(max_size, 1_048_576)} MB (#{max_size} bytes)."
                }
              }
            }
          }
        }
      },
      responses: %{
        "200" => %{description: "File uploaded successfully."},
        "404" => response("Upload not found.", "ErrorResponse"),
        "422" => response("Invalid file upload.", "ErrorResponse")
      }
    }
  end

  defp response(description, schema) do
    %{
      description: description,
      content: %{
        "application/json" => %{
          schema: ref_schema(schema)
        }
      }
    }
  end

  defp object_schema(properties, required) do
    %{
      type: "object",
      properties: properties,
      required: required,
      additionalProperties: false
    }
  end

  defp string_schema(description, opts \\ []) do
    Map.merge(
      %{type: "string", description: description},
      Map.new(opts)
    )
  end

  defp ref_schema(name) do
    %{"$ref" => "#/components/schemas/#{name}"}
  end
end

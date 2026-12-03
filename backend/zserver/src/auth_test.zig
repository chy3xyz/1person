//! Regression coverage for the ownership of a validated token.
//!
//! `validateToken` returns the user id and the email as two strings it
//! allocated with the allocator it was given. Every authenticated request
//! went through it, and the middleware never released the two copies —
//! every request leaked a UUID and an email address. The WebSocket
//! handshake released the email but not the id.
//!
//! `UserToken.deinit` is the boundary that makes the ownership explicit:
//! the caller has one call to make, and it names both strings.

const std = @import("std");
const testing = std.testing;
const auth = @import("auth.zig");
const Config = @import("config.zig").Config;

/// A configuration with just enough for the token helpers.
fn testConfig() Config {
    return .{
        .port = 0,
        .db_url = "",
        .jwt_secret = "test-secret",
        .redis_url = null,
        .public_url = "",
        .allowed_origins = &.{},
        .trusted_proxies = &.{},
        .allowed_emails = &.{},
        .allowed_email_domains = &.{},
        .app_env = "test",
        .cookie_domain = null,
        .auth_token_ttl = 3600,
        .rate_limit_auth = 0,
        .rate_limit_auth_verify = 0,
        .dev_verification_code = null,
        .stripe_webhook_secret = null,
        .github_webhook_secret = null,
        .google_client_id = null,
        .google_client_secret = null,
        .resend_api_key = null,
        .resend_from_email = "",
        .github_app_slug = null,
        .service_token = "",
        .shutdown_grace_ms = 0,
        .app = .{
            .allow_signup = true,
            .google_client_id = "",
            .workspace_creation_disabled = false,
            .daemon_server_url = null,
            .daemon_app_url = null,
            .posthog_key = null,
            .posthog_host = null,
            .analytics_environment = "test",
        },
        .arena = std.heap.ArenaAllocator.init(testing.allocator),
    };
}

test "validateToken hands the caller two strings it owns" {
    var cfg = testConfig();
    defer cfg.deinit();

    const token = try auth.createToken(testing.allocator, &cfg, "user-1", "user@example.com");
    defer testing.allocator.free(token);

    const info = try auth.validateToken(testing.allocator, &cfg, token);
    // The two strings belong to the caller. Without this the testing
    // allocator reports the leak — and if the two came from a different
    // allocator, the free itself would be the wrong one.
    defer info.deinit(testing.allocator);

    try testing.expectEqualStrings("user-1", info.user_id);
    try testing.expectEqualStrings("user@example.com", info.email);
}

test "UserToken.deinit releases both strings" {
    const allocator = testing.allocator;

    var info = auth.UserToken{
        .user_id = try allocator.dupe(u8, "user-2"),
        .email = try allocator.dupe(u8, "other@example.com"),
    };
    info.deinit(allocator);

    // Nothing to assert: the testing allocator reports the leak if
    // `deinit` left either string behind.
}

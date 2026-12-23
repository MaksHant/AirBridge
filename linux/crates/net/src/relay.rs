//! The relay: a server the user runs themselves (issue #34). A device says "I am online at this id" (`here`) and
//! its paired devices ask where it is (`find`); the two then talk through a byte pipe of that server, with
//! AirBridge's own end-to-end session running inside it unchanged (§3).

use serde_json::{json, Value};
use std::time::Duration;

/// The room a device is in: which pipe to dial and the token that says who we are in it.
#[derive(Debug, Clone)]
pub struct RelayRoom {
    pub name: String,
    pub role: String,
    pub token: String,
    pub data_host: String,
    pub data_port: u16,
}

/// What "Test" in Settings › My server heard back.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Reach {
    /// The server is there and took this key.
    Ok,
    /// It answered 401: the key is not the server's.
    BadKey,
    /// Nothing came back (a wrong address, no network, something else on that address): why.
    Failed(String),
}

/// The port the pipe listens on when the server does not say (it does: `data_port` in the answer).
pub const DEFAULT_DATA_PORT: u16 = 9443;

/// "Where is this id": the guest token of a device that announced itself with [`here`].
pub fn find(address: &str, key: &str, id: &str) -> Result<RelayRoom, String> {
    room(address, key, "/v1/find", json!({ "id": id }))
}

/// "I am online at this id": the host token of this computer's own pipe. Announcing again replaces the pipe this
/// computer held before, so a restarted app is never locked out by its own old session.
pub fn here(address: &str, key: &str, id: &str) -> Result<RelayRoom, String> {
    room(address, key, "/v1/here", json!({ "id": id }))
}

/// "Are you there, and do you take our key": `GET /v1/health`, the one call that says nothing about any device.
/// The server wants the key on every call, so a wrong one comes back as 401 and is told apart from no answer.
pub fn health(address: &str, key: &str) -> Reach {
    let raw = address.trim().trim_end_matches('/');
    if raw.is_empty() {
        return Reach::Failed("no relay address".into());
    }
    let agent = ureq::AgentBuilder::new().timeout(Duration::from_secs(8)).build();
    let mut req = agent.get(&format!("{raw}/v1/health"));
    if !key.trim().is_empty() {
        req = req.set("X-Relay-Key", key.trim());
    }
    match req.call() {
        Ok(_) => Reach::Ok,
        Err(ureq::Error::Status(401, _)) => Reach::BadKey,
        Err(e) => Reach::Failed(e.to_string()),
    }
}

fn room(address: &str, key: &str, path: &str, body: Value) -> Result<RelayRoom, String> {
    let raw = address.trim().trim_end_matches('/');
    let host = host_of(raw).ok_or_else(|| "no relay address".to_string())?;
    let agent = ureq::AgentBuilder::new().timeout(Duration::from_secs(15)).build();
    let mut req = agent.post(&format!("{raw}{path}")).set("Content-Type", "application/json");
    if !key.trim().is_empty() {
        req = req.set("X-Relay-Key", key.trim());
    }
    let answer = req.send_string(&body.to_string()).map_err(|e| e.to_string())?;
    let text = answer.into_string().map_err(|e| e.to_string())?;
    let v: Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
    let token = v.get("token").and_then(Value::as_str).unwrap_or_default().to_string();
    if token.is_empty() {
        return Err("the relay sent no token".into());
    }
    let port = v
        .get("data_port")
        .and_then(Value::as_u64)
        .filter(|p| *p > 0 && *p <= u16::MAX as u64)
        .unwrap_or(DEFAULT_DATA_PORT as u64) as u16;
    Ok(RelayRoom {
        name: v.get("room").and_then(Value::as_str).unwrap_or_default().to_string(),
        role: v.get("role").and_then(Value::as_str).unwrap_or_default().to_string(),
        token,
        data_host: host,
        data_port: port,
    })
}

/// The host part of an address: `https://relay.example.com/` → `relay.example.com`.
fn host_of(raw: &str) -> Option<String> {
    let s = raw.strip_prefix("https://").or_else(|| raw.strip_prefix("http://")).unwrap_or(raw);
    let s = s.split('/').next()?;
    let s = s.split(':').next()?;
    (!s.is_empty()).then(|| s.to_string())
}

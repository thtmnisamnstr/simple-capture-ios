//! The one error type that crosses the FFI (docs/PLAN.md G.2): `ScError::Message { text }`.

use std::fmt;

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum ScError {
    Message { text: String },
}

impl ScError {
    pub fn msg(text: impl Into<String>) -> ScError {
        ScError::Message { text: text.into() }
    }
}

impl fmt::Display for ScError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ScError::Message { text } => f.write_str(text),
        }
    }
}

impl std::error::Error for ScError {}

impl From<String> for ScError {
    fn from(text: String) -> Self {
        ScError::Message { text }
    }
}

impl From<&str> for ScError {
    fn from(text: &str) -> Self {
        ScError::msg(text)
    }
}

impl From<anyhow::Error> for ScError {
    fn from(e: anyhow::Error) -> Self {
        ScError::msg(format!("{e:#}"))
    }
}

impl From<serde_json::Error> for ScError {
    fn from(e: serde_json::Error) -> Self {
        ScError::msg(format!("bad JSON: {e}"))
    }
}

impl From<std::io::Error> for ScError {
    fn from(e: std::io::Error) -> Self {
        ScError::msg(e.to_string())
    }
}

pub type ScResult<T> = Result<T, ScError>;

impl From<sc_core::Error> for ScError {
    fn from(e: sc_core::Error) -> Self {
        ScError::msg(e.to_string())
    }
}

impl From<sc_platform::Error> for ScError {
    fn from(e: sc_platform::Error) -> Self {
        ScError::msg(e.to_string())
    }
}

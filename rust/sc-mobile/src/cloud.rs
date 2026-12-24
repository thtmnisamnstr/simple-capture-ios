//! Copies through the person's own iCloud (ADR-098, desktop ADR-101). Everything is the Mac's
//! `sc_core::cloud`; Swift says which folder stands for iCloud, keeps the switch and shows it.

use std::path::PathBuf;
use std::sync::{Arc, PoisonError, RwLock};

use sc_core::cloud::{Cloud, Device, Drive, Folder};
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, arg, opt_arg};

#[derive(Default)]
pub struct Slot(RwLock<Option<Arc<Cloud>>>);

fn icloud() -> Result<Arc<dyn Drive>, String> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    return Ok(Arc::new(sc_av_apple::icloud::ICloud::new()));
    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    Err("iCloud needs an Apple device.".into())
}

impl Engine {
    fn cloud(&self) -> Result<Arc<Cloud>, String> {
        let slot = self.cloud.0.read().unwrap_or_else(PoisonError::into_inner);
        slot.clone().ok_or_else(|| "Turn on iCloud first.".into())
    }

    /// Changes no engine state but the open editor's save, so it may run beside other calls: the
    /// first look at iCloud can take seconds.
    pub(crate) fn cloud_action(&self, action: &str, args: &Value) -> Reply {
        match action {
            "cloud_setup" => {
                let device = Device {
                    id: arg(args, "device_id")?,
                    name: arg(args, "device_name")?,
                };
                let drive = match opt_arg::<PathBuf>(args, "folder")? {
                    Some(folder) => Arc::new(Folder(folder)),
                    None => icloud()?,
                };
                let events = self.events.clone();
                let cloud = Cloud::new(
                    drive,
                    device,
                    Box::new(move |out| {
                        if out.op == "take" && out.ok && !out.already {
                            events.on_event("library-changed".into(), "{}".into());
                        }
                        events.on_event("cloud-changed".into(), json!(out).to_string());
                    }),
                );
                *self.cloud.0.write().unwrap_or_else(PoisonError::into_inner) = Some(cloud);
            }
            "cloud_status" => return Ok(json!(self.cloud()?.status(&self.projects_dir()))),
            "cloud_expire" => {
                self.cloud()?.expire();
            }
            "cloud_put" => {
                let cloud = self.cloud()?;
                let dir = self.library_dir(args)?;
                if self.editor_dir().as_deref() == Some(dir.as_path()) {
                    self.editor_save_now();
                }
                cloud.put(dir, self.projects_dir())?;
            }
            "cloud_take" => self
                .cloud()?
                .take(&arg::<String>(args, "item")?, self.projects_dir())?,
            "cloud_cancel" => self.cloud()?.cancel(),
            "cloud_remove" => self.cloud()?.remove(&arg::<String>(args, "item")?)?,
            other => return Err(format!("unknown app action {other:?}")),
        }
        Ok(Value::Null)
    }
}

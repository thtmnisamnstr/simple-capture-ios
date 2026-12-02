//! Where the editor preview's frames go: the native arm of the desktop sink
//! (engine/app/src/sink.rs), a surface on the `CAMetalLayer` Swift attached.

use sc_geometry::SizePx;
use sc_render::{Compositor, FrameJob};

pub struct Sink {
    surface: sc_render::NativeSurface,
}

impl Sink {
    /// `layer` is a `CAMetalLayer` pointer from `EditorSession::attach_layer`.
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    pub fn open(compositor: &Compositor, layer: usize) -> Result<Sink, String> {
        let layer = std::ptr::NonNull::new(layer as *mut std::ffi::c_void)
            .ok_or_else(|| "null layer".to_string())?;
        // SAFETY: Swift keeps the layer alive until `detach_layer` returns, and the render
        // thread drops this sink before it acknowledges the detach.
        let surface =
            unsafe { compositor.metal_layer_surface(layer) }.map_err(|e| e.to_string())?;
        Ok(Sink { surface })
    }

    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    pub fn open(_compositor: &Compositor, _layer: usize) -> Result<Sink, String> {
        Err("no native layer on this platform".into())
    }

    pub fn native(&self) -> bool {
        true
    }

    /// Draws `job` with its canvas at `at` in the drawable over `clear`. `Ok(false)`: not on
    /// screen, nothing drawn.
    pub fn show(
        &mut self,
        compositor: &mut Compositor,
        job: &FrameJob,
        drawable: SizePx,
        at: (u32, u32),
        clear: [u8; 3],
    ) -> sc_render::Result<bool> {
        compositor.present(job, &mut self.surface, drawable, at, clear)
    }
}

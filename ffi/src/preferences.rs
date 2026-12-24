//! What the user chose in Settings.

use surca_core::settings::{OWN_ACCENT, Values};

use crate::error::Result;
use crate::journal::Journal;

#[uniffi::export]
impl Journal {
    /// The app's color: 0 the system's, `n` the list's `n - 1`, 255 the
    /// user's own.
    pub fn accent(&self) -> u8 {
        self.lock().settings.get().accent
    }

    /// The user's own color: red, green and blue.
    pub fn accent_rgb(&self) -> Vec<u8> {
        self.lock().settings.get().own_color.to_vec()
    }

    /// # Errors
    /// I/O failures.
    pub fn set_accent(&self, accent: u8) -> Result<()> {
        self.change(|v| v.accent = accent)
    }

    /// Makes a color the user's own, and the app's.
    ///
    /// # Errors
    /// I/O failures.
    pub fn set_accent_rgb(&self, red: u8, green: u8, blue: u8) -> Result<()> {
        self.change(|v| {
            v.accent = OWN_ACCENT;
            v.own_color = [red, green, blue];
        })
    }

    /// Whether the app asks for Face ID, Touch ID or the passcode when it
    /// opens.
    pub fn locked(&self) -> bool {
        self.lock().settings.get().locked
    }

    /// # Errors
    /// I/O failures.
    pub fn set_locked(&self, locked: bool) -> Result<()> {
        self.change(|v| v.locked = locked)
    }
}

impl Journal {
    fn change(&self, change: impl FnOnce(&mut Values)) -> Result<()> {
        let mut s = self.lock();
        let mut values = s.settings.get();
        change(&mut values);
        Ok(s.settings.set(values)?)
    }
}

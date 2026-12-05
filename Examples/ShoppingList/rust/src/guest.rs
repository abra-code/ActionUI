//! The ActionUI side of the example: the start function the Swift App calls, and the handlers.
//!
//! The Swift App calls `shopping_list_start` once, from its init, on the main thread. The function
//! registers handlers, opens the window and returns; the SwiftUI App shell runs the app and calls the
//! handlers on the main thread. The handlers keep the app's state (`Rc<RefCell<State>>`), which lives
//! as long as they do.

use std::cell::RefCell;
use std::rc::Rc;

use actionui::{preferences, ActionContext, App, LogLevel, ModalStyle, Window};

use crate::list::ShoppingList;

// The ids of shared/ShoppingList.json and shared/ItemSheet.json.
const NEW_ITEM: i64 = 2;
const LIST: i64 = 3;
const STATUS: i64 = 4;
const ITEM_NAME: i64 = 21;

/// The preference that keeps the list between runs: JSON text, an array of names.
const ITEMS_KEY: &str = "items";

/// The sheet that renames or deletes an item. Built in, so the same text works where resources are not
/// plain files (Android).
const ITEM_SHEET: &str = include_str!("../../shared/ItemSheet.json");

struct State {
    list: ShoppingList,
    /// The item the sheet is open for.
    editing: Option<String>,
    /// What the app last heard from the system, for the status line.
    lifecycle: String,
    activations: u32,
    /// Why the last change was refused, until the next change succeeds.
    notice: Option<String>,
}

type Shared = Rc<RefCell<State>>;

fn log(level: LogLevel, message: &str) {
    let _ = actionui::log::log(level, message);
}

#[unsafe(no_mangle)]
pub extern "C" fn shopping_list_start() {
    let app = match App::new() {
        Ok(app) => app,
        Err(error) => {
            log(LogLevel::Error, &format!("shopping list: the app could not start: {error}"));
            return;
        }
    };
    let saved = preferences::get(ITEMS_KEY).ok().flatten().unwrap_or_default();
    let state: Shared = Rc::new(RefCell::new(State {
        list: ShoppingList::from_json(&saved),
        editing: None,
        lifecycle: "Starting.".to_string(),
        activations: 0,
        notice: None,
    }));

    let window = match app.present_window_from_resource("ShoppingList.json", Some("Shopping List")) {
        Ok(window) => window,
        Err(error) => {
            log(LogLevel::Error, &format!("shopping list: the window could not open: {error}"));
            return;
        }
    };
    show(&window, &state.borrow());

    let shared = state.clone();
    app.on_action("item.add", move |context| add(&shared, context));
    let shared = state.clone();
    app.on_action("item.selected", move |context| open_sheet(&shared, context));
    let shared = state.clone();
    app.on_action("item.rename", move |context| rename(&shared, context));
    let shared = state.clone();
    app.on_action("item.delete", move |context| delete(&shared, context));
    // macOS only (ItemSheet.json's toolbar:macos): a macOS sheet has no swipe down. Closing the sheet runs
    // item.sheet.closed, which forgets the item.
    app.on_action("item.cancel", |context| {
        let _ = context.window.dismiss_modal();
    });
    let shared = state.clone();
    app.on_action("item.sheet.closed", move |context| {
        shared.borrow_mut().editing = None;
        let _ = context.window.clear_selection(LIST);
    });

    // Lifecycle: the status line says what the app last heard. The list is saved on every change, so
    // nothing needs saving when the app goes to the background.
    let (shared, main) = (state.clone(), window.clone());
    app.on_did_finish_launching(move || lifecycle(&shared, &main, "Launched."));
    let (shared, main) = (state.clone(), window.clone());
    app.on_did_become_active(move || {
        let times = {
            let mut state = shared.borrow_mut();
            state.activations += 1;
            state.activations
        };
        let plural = if times == 1 { "" } else { "s" };
        lifecycle(&shared, &main, &format!("Became active {times} time{plural}."));
    });
    let (shared, main) = (state, window);
    app.on_did_resign_active(move || lifecycle(&shared, &main, "Inactive."));
}

fn lifecycle(state: &Shared, window: &Window, event: &str) {
    state.borrow_mut().lifecycle = event.to_string();
    let _ = window.set_string(STATUS, &status_line(&state.borrow()));
}

/// The rows and the status line, from the state.
fn show(window: &Window, state: &State) {
    if let Err(error) = window.set_rows(LIST, &state.list.rows()) {
        log(LogLevel::Warning, &format!("shopping list: the rows were not set: {error}"));
    }
    let _ = window.set_string(STATUS, &status_line(state));
}

fn status_line(state: &State) -> String {
    let items = match state.list.items().len() {
        0 => "No items.".to_string(),
        1 => "1 item.".to_string(),
        count => format!("{count} items."),
    };
    match &state.notice {
        Some(notice) => format!("{notice} {items} {}", state.lifecycle),
        None => format!("{items} {}", state.lifecycle),
    }
}

/// Saves the list, then shows it. A failed save is logged: the list on screen is still right.
fn changed(state: &Shared, window: &Window) {
    let state = state.borrow();
    if let Err(error) = preferences::set(ITEMS_KEY, &state.list.to_json()) {
        log(LogLevel::Warning, &format!("shopping list: the list was not saved: {error}"));
    }
    show(window, &state);
}

/// The result of a change: on success the notice goes and the list is saved; on a refusal the notice says
/// why.
fn record<T>(state: &Shared, window: &Window, result: Result<T, crate::list::Refusal>) -> bool {
    let succeeded = result.is_ok();
    state.borrow_mut().notice = result.err().map(|refusal| refusal.to_string());
    if succeeded {
        changed(state, window);
    } else {
        show(window, &state.borrow());
    }
    succeeded
}

fn add(state: &Shared, context: &ActionContext) {
    let window = &context.window;
    let name = window.get_string(NEW_ITEM).ok().flatten().unwrap_or_default();
    // Return in an empty field, or Add with nothing typed: nothing to do.
    if name.trim().is_empty() {
        return;
    }
    let result = state.borrow_mut().list.add(&name);
    if record(state, window, result) {
        let _ = window.set_string(NEW_ITEM, "");
    }
}

fn open_sheet(state: &Shared, context: &ActionContext) {
    let window = &context.window;
    // The selected row as a one-element array; empty when the user deselected.
    let selected: Vec<String> = window.get_value(LIST).ok().flatten().unwrap_or_default();
    let Some(name) = selected.into_iter().next() else { return };
    state.borrow_mut().editing = Some(name.clone());
    if let Err(error) = window.present_modal(ITEM_SHEET, ModalStyle::Sheet, Some("item.sheet.closed")) {
        log(LogLevel::Warning, &format!("shopping list: the item sheet did not open: {error}"));
        state.borrow_mut().editing = None;
        let _ = window.clear_selection(LIST);
        return;
    }
    let _ = window.set_string(ITEM_NAME, &name);
}

fn rename(state: &Shared, context: &ActionContext) {
    let window = &context.window;
    let Some(old) = state.borrow().editing.clone() else { return };
    let new = window.get_string(ITEM_NAME).ok().flatten().unwrap_or_default();
    let result = state.borrow_mut().list.rename(&old, &new);
    record(state, window, result);
    let _ = window.dismiss_modal();
}

fn delete(state: &Shared, context: &ActionContext) {
    let window = &context.window;
    let Some(name) = state.borrow().editing.clone() else { return };
    let result = state.borrow_mut().list.remove(&name);
    record(state, window, result);
    let _ = window.dismiss_modal();
}

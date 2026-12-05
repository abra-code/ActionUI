//! The shopping list: item names in the order they were added. No ActionUI here, so the logic is
//! tested on its own.
//!
//! Names are unique, compared without regard to case: a List reports its selected row by the row's
//! text, so the text must identify the item.

use std::fmt;

/// Why a change was not made.
#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    /// The name is empty, or only spaces.
    Empty,
    /// Another item already has the name (as it is written on the list).
    Duplicate(String),
    /// No item has the name.
    Missing(String),
}

impl fmt::Display for Refusal {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Refusal::Empty => write!(formatter, "An item needs a name."),
            Refusal::Duplicate(name) => write!(formatter, "\"{name}\" is on the list already."),
            Refusal::Missing(name) => write!(formatter, "\"{name}\" is not on the list."),
        }
    }
}

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct ShoppingList {
    items: Vec<String>,
}

impl ShoppingList {
    /// The list saved as JSON text (an array of strings). Text that is not such an array gives an
    /// empty list, so a damaged preference never stops the app.
    pub fn from_json(text: &str) -> Self {
        let items: Vec<String> = serde_json::from_str(text).unwrap_or_default();
        let mut list = ShoppingList::default();
        for item in items {
            let _ = list.add(&item);
        }
        list
    }

    /// The list as JSON text, for saving.
    pub fn to_json(&self) -> String {
        serde_json::to_string(&self.items).unwrap_or_else(|_| "[]".to_string())
    }

    pub fn items(&self) -> &[String] {
        &self.items
    }

    /// The rows of a List: one column, the name.
    pub fn rows(&self) -> Vec<[&str; 1]> {
        self.items.iter().map(|item| [item.as_str()]).collect()
    }

    /// Adds `name` (without surrounding spaces) at the end; returns the name as added.
    pub fn add(&mut self, name: &str) -> Result<String, Refusal> {
        let name = Self::clean(name)?;
        if let Some(index) = self.position(&name) {
            return Err(Refusal::Duplicate(self.items[index].clone()));
        }
        self.items.push(name.clone());
        Ok(name)
    }

    /// Renames the item `old` to `new`, in place. A change of case only is allowed.
    pub fn rename(&mut self, old: &str, new: &str) -> Result<String, Refusal> {
        let new = Self::clean(new)?;
        let Some(index) = self.position(old) else {
            return Err(Refusal::Missing(old.to_string()));
        };
        if let Some(other) = self.position(&new)
            && other != index
        {
            return Err(Refusal::Duplicate(self.items[other].clone()));
        }
        self.items[index] = new.clone();
        Ok(new)
    }

    /// Removes the item `name`.
    pub fn remove(&mut self, name: &str) -> Result<(), Refusal> {
        let Some(index) = self.position(name) else {
            return Err(Refusal::Missing(name.to_string()));
        };
        self.items.remove(index);
        Ok(())
    }

    fn clean(name: &str) -> Result<String, Refusal> {
        let name = name.trim();
        if name.is_empty() { Err(Refusal::Empty) } else { Ok(name.to_string()) }
    }

    fn position(&self, name: &str) -> Option<usize> {
        let name = name.trim().to_lowercase();
        self.items.iter().position(|item| item.to_lowercase() == name)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds_in_order_without_spaces() {
        let mut list = ShoppingList::default();
        assert_eq!(list.add("  Milk "), Ok("Milk".to_string()));
        assert_eq!(list.add("Bread"), Ok("Bread".to_string()));
        assert_eq!(list.items(), ["Milk", "Bread"]);
        assert_eq!(list.rows(), vec![["Milk"], ["Bread"]]);
    }

    #[test]
    fn refuses_empty_and_duplicate_names() {
        let mut list = ShoppingList::default();
        list.add("Milk").unwrap();
        assert_eq!(list.add("   "), Err(Refusal::Empty));
        assert_eq!(list.add("milk"), Err(Refusal::Duplicate("Milk".to_string())));
        assert_eq!(list.items(), ["Milk"]);
    }

    #[test]
    fn renames_in_place() {
        let mut list = ShoppingList::default();
        list.add("Milk").unwrap();
        list.add("Bread").unwrap();
        assert_eq!(list.rename("Milk", "Oat milk"), Ok("Oat milk".to_string()));
        assert_eq!(list.rename("bread", "BREAD"), Ok("BREAD".to_string()), "a change of case only");
        assert_eq!(list.rename("Oat milk", "bread"), Err(Refusal::Duplicate("BREAD".to_string())));
        assert_eq!(list.rename("Eggs", "Ham"), Err(Refusal::Missing("Eggs".to_string())));
        assert_eq!(list.items(), ["Oat milk", "BREAD"]);
    }

    #[test]
    fn removes() {
        let mut list = ShoppingList::default();
        list.add("Milk").unwrap();
        assert_eq!(list.remove("MILK"), Ok(()));
        assert_eq!(list.remove("Milk"), Err(Refusal::Missing("Milk".to_string())));
        assert!(list.items().is_empty());
    }

    #[test]
    fn saves_and_reads_back_as_json() {
        let mut list = ShoppingList::default();
        list.add("Milk").unwrap();
        list.add("\"Fancy\" cheese").unwrap();
        let text = list.to_json();
        assert_eq!(text, r#"["Milk","\"Fancy\" cheese"]"#);
        assert_eq!(ShoppingList::from_json(&text), list);
    }

    #[test]
    fn damaged_text_reads_as_an_empty_list() {
        assert!(ShoppingList::from_json("").items().is_empty());
        assert!(ShoppingList::from_json("{\"not\": \"a list\"}").items().is_empty());
        // Duplicates in saved text (edited by hand) are dropped, the first kept.
        assert_eq!(ShoppingList::from_json(r#"["Milk","milk"," "]"#).items(), ["Milk"]);
    }
}

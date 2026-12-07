// Compares the hand-written declarations in src/lib.rs with the C declarations of what is
// being linked. Fails when a function exists on one side only, or when its parameters or
// return type differ.
//
// macOS: the frameworks' generated headers. They name the enums and the callback types
// but do not define them; those are compared with the hand-written C headers the
// frameworks ship beside them.
//
// Linux: the library package's hand-written C headers, leaving out their Apple-only part,
// for both comparisons (the box build checks them against the generated ones), and the
// generated header of ActionUIRemote, which has no hand-written one; src/lib.rs's blocks
// marked macOS only are left out. On macOS, its blocks marked Linux only are left out.
//
// On both, src/lib.rs's blocks marked Windows only are left out (and the headers' Windows part
// on Linux); the test does not run on Windows.

#![cfg(any(target_os = "macos", target_os = "linux"))]

use std::collections::BTreeMap;
use std::fs;
use std::path::Path;

#[cfg(target_os = "macos")]
const HEADERS: [&str; 3] = [
    "ActionUICAdapter.framework/Headers/ActionUICAdapter-Swift.h",
    "ActionUIAppKitApplication.framework/Headers/ActionUIAppKitApplication-Swift.h",
    "ActionUIRemote.framework/Headers/ActionUIRemote-Swift.h",
];

#[cfg(target_os = "macos")]
const TYPE_HEADERS: [&str; 2] = [
    "ActionUICAdapter.framework/Headers/ActionUIC.h",
    "ActionUIAppKitApplication.framework/Headers/ActionUIApp.h",
];

#[cfg(target_os = "macos")]
const LINKED_DIR: &str = env!("ACTIONUI_SYS_FRAMEWORKS_DIR");

#[cfg(target_os = "linux")]
const HEADERS: [&str; 3] = [
    "include/ActionUICAdapter/ActionUIC.h",
    "include/ActionUIAppKitApplication/ActionUIApp.h",
    "include/ActionUIRemote/ActionUIRemote-Swift.h",
];

#[cfg(target_os = "linux")]
const TYPE_HEADERS: [&str; 2] = ["include/ActionUICAdapter/ActionUIC.h", "include/ActionUIAppKitApplication/ActionUIApp.h"];

#[cfg(target_os = "linux")]
const LINKED_DIR: &str = env!("ACTIONUI_SYS_LIBRARY_DIR");

const RUST_SOURCE: &str = include_str!("../src/lib.rs");

/// A function reduced to comparable text: `name(param: type, ...) -> type`.
type Signatures = BTreeMap<String, String>;

fn rust_type_for_c(c_type: &str) -> String {
    // "char*" and "char *" are the same type.
    let cleaned = c_type.replace("_Nonnull", "").replace("_Nullable", "").replace('*', " * ");
    let normalized = cleaned.split_whitespace().collect::<Vec<_>>().join(" ");
    match normalized.as_str() {
        "void" => "",
        "bool" => "bool",
        "int64_t" => "i64",
        "double" => "f64",
        // Swift's Int, as a @c declaration prints it and the hand-written headers spell it.
        "ptrdiff_t" => "isize",
        "char const *" => "*const c_char",
        "const char *" => "*const c_char",
        "char *" => "*mut c_char",
        "void *" => "*mut c_void",
        "bool *" => "*mut bool",
        "double *" => "*mut f64",
        "int64_t *" => "*mut i64",
        // Enums and callback types have the same name on both sides.
        other => other,
    }
    .to_string()
}

/// Splits a parameter list at the commas outside parentheses, so that a parameter whose type is
/// a function pointer stays whole: the generated headers spell a Swift `@convention(c)` type
/// inline, as `ret (* _Nullable name)(arg, arg)`, and Rust as `Option<unsafe extern "C" fn(arg,
/// arg) -> ret>`.
fn split_top_level(text: &str) -> Vec<&str> {
    let mut parts = Vec::new();
    let mut depth = 0usize;
    let mut start = 0;
    for (index, character) in text.char_indices() {
        match character {
            '(' => depth += 1,
            ')' => depth = depth.saturating_sub(1),
            ',' if depth == 0 => {
                parts.push(&text[start..index]);
                start = index + 1;
            }
            _ => {}
        }
    }
    parts.push(&text[start..]);
    parts
}

/// A C parameter of function pointer type, `ret (* nullability name)(args)`, as its name and the
/// Rust type src/lib.rs must spell for it; None for any other parameter. A nullable pointer is an
/// Option in Rust, a non-null one the bare function type.
fn function_pointer_param(param: &str) -> Option<(String, String)> {
    let param = param.trim();
    let star = param.find("(*")?;
    let name_close = star + param[star..].find(')')?;
    let args_open = name_close + 1 + param[name_close + 1..].find('(')?;
    let args_close = param.rfind(')')?;

    let return_c_type = &param[..star];
    let pointer_part = &param[star + 2..name_close];
    let (_, name) = split_trailing_identifier(pointer_part);
    let nullable = !pointer_part.contains("_Nonnull");

    let args_text = param[args_open + 1..args_close].trim();
    let args = if args_text == "void" || args_text.is_empty() {
        Vec::new()
    } else {
        split_top_level(args_text).into_iter().map(rust_type_for_c).collect()
    };
    let return_type = rust_type_for_c(return_c_type);
    let mut function = format!("unsafe extern \"C\" fn({})", args.join(", "));
    if !return_type.is_empty() {
        function = format!("{function} -> {return_type}");
    }
    let rust_type = if nullable { format!("Option<{function}>") } else { function };
    Some((name.to_string(), rust_type))
}

/// Splits "type name" at the last identifier.
fn split_trailing_identifier(text: &str) -> (&str, &str) {
    let text = text.trim();
    let start = text
        .rfind(|c: char| !(c.is_ascii_alphanumeric() || c == '_'))
        .map(|index| index + 1)
        .unwrap_or(0);
    (text[..start].trim(), &text[start..])
}

fn signature(name: &str, params: &[(String, String)], return_type: &str) -> String {
    let list = params
        .iter()
        .map(|(param_name, param_type)| format!("{param_name}: {param_type}"))
        .collect::<Vec<_>>()
        .join(", ");
    if return_type.is_empty() {
        format!("{name}({list})")
    } else {
        format!("{name}({list}) -> {return_type}")
    }
}

/// The function declarations of a generated header, each as `type name(parameters)`. A
/// universal framework's header repeats every declaration once per architecture; the
/// caller's map keeps one.
#[cfg(target_os = "macos")]
fn declarations(text: &str) -> Vec<&str> {
    text.lines().filter_map(|line| line.strip_prefix("SWIFT_EXTERN ")).collect()
}

/// The function declarations of a hand-written header outside its Apple-only part, or of a
/// generated one, each as `type name(parameters)`.
#[cfg(target_os = "linux")]
fn declarations(text: &str) -> Vec<&str> {
    let mut found = Vec::new();
    let mut apple_only = false;
    for line in text.lines() {
        if let Some(declaration) = line.strip_prefix("SWIFT_EXTERN ") {
            found.push(declaration);
            continue;
        }
        let code = line.split("//").next().unwrap_or("").trim();
        if code == "#if defined(__APPLE__)" || code == "#if defined(_WIN32)" {
            apple_only = true;
        } else if apple_only && code == "#endif" {
            apple_only = false;
        } else if !apple_only {
            if let Some(declaration) = code.strip_suffix("ACTIONUI_NOEXCEPT;") {
                found.push(declaration.trim());
            }
        }
    }
    found
}

fn header_signatures(linked_dir: &Path) -> Signatures {
    let mut signatures = Signatures::new();
    for header in HEADERS {
        let path = linked_dir.join(header);
        let text = fs::read_to_string(&path)
            .unwrap_or_else(|error| panic!("cannot read {}: {error}", path.display()));
        for declaration in declarations(&text) {
            let open = declaration.find('(').expect("declaration has a parameter list");
            let close = declaration.rfind(')').expect("declaration has a parameter list");
            let (return_c_type, name) = split_trailing_identifier(&declaration[..open]);
            let params_text = declaration[open + 1..close].trim();
            let mut params = Vec::new();
            if params_text != "void" && !params_text.is_empty() {
                for param in split_top_level(params_text) {
                    if let Some((param_name, rust_type)) = function_pointer_param(param) {
                        params.push((param_name, rust_type));
                        continue;
                    }
                    let (param_c_type, param_name) = split_trailing_identifier(param);
                    params.push((param_name.to_string(), rust_type_for_c(param_c_type)));
                }
            }
            signatures.insert(
                name.to_string(),
                signature(name, &params, &rust_type_for_c(return_c_type)),
            );
        }
    }
    signatures
}

/// The lines of src/lib.rs compiled on this system: without the `extern` blocks marked
/// `#[cfg(target_os = "windows")]` (this test runs on macOS and Linux only) and, off macOS,
/// those marked `#[cfg(target_os = "macos")]` or Apple only (`#[cfg(any(target_os = "macos", target_os = "ios"))]`).
fn compiled_rust_lines() -> Vec<&'static str> {
    let mut lines = Vec::new();
    let mut skipped_next = false;
    let mut in_skipped_block = false;
    for line in RUST_SOURCE.lines() {
        if in_skipped_block {
            in_skipped_block = line != "}";
            continue;
        }
        if line == "#[cfg(target_os = \"windows\")]"
            || (cfg!(not(target_os = "linux")) && line == "#[cfg(target_os = \"linux\")]")
            || (cfg!(not(target_os = "macos"))
                && (line == "#[cfg(target_os = \"macos\")]"
                    || line == "#[cfg(any(target_os = \"macos\", target_os = \"ios\"))]"))
        {
            skipped_next = true;
            continue;
        }
        if skipped_next && line.starts_with("unsafe extern \"C\" {") {
            skipped_next = false;
            in_skipped_block = true;
            continue;
        }
        // Other attributes may stand between the gate and the block.
        if !line.starts_with("#[") {
            skipped_next = false;
        }
        lines.push(line);
    }
    lines
}

fn rust_signatures() -> Signatures {
    let mut signatures = Signatures::new();
    for line in compiled_rust_lines() {
        let Some(declaration) = line.trim().strip_prefix("pub fn ") else {
            continue;
        };
        let declaration = declaration.trim_end_matches(';');
        let open = declaration.find('(').expect("declaration has a parameter list");
        let close = declaration.rfind(')').expect("declaration has a parameter list");
        let name = &declaration[..open];
        let return_type = declaration[close + 1..].trim().trim_start_matches("->").trim();
        let mut params = Vec::new();
        let params_text = declaration[open + 1..close].trim();
        if !params_text.is_empty() {
            for param in split_top_level(params_text) {
                let (param_name, param_type) = param.split_once(':').expect("parameter has a type");
                params.push((param_name.trim().to_string(), param_type.trim().to_string()));
            }
        }
        signatures.insert(name.to_string(), signature(name, &params, return_type));
    }
    signatures
}

fn differences(in_headers: &Signatures, in_rust: &Signatures) -> Vec<String> {
    let mut problems = Vec::new();
    for (name, header_signature) in in_headers {
        match in_rust.get(name) {
            None => problems.push(format!("missing in src/lib.rs: {header_signature}")),
            Some(rust_signature) if rust_signature != header_signature => problems.push(format!(
                "differs:\n    header: {header_signature}\n    rust:   {rust_signature}"
            )),
            Some(_) => {}
        }
    }
    for (name, rust_signature) in in_rust {
        if !in_headers.contains_key(name) {
            problems.push(format!("not in any header: {rust_signature}"));
        }
    }
    problems
}

#[test]
fn declarations_match_the_headers() {
    let linked_dir = Path::new(LINKED_DIR);
    let in_headers = header_signatures(linked_dir);
    let in_rust = rust_signatures();

    assert!(
        in_headers.len() > 50,
        "only {} declarations found in the headers under {}; the header format may have changed",
        in_headers.len(),
        linked_dir.display()
    );

    let problems = differences(&in_headers, &in_rust);
    assert!(
        problems.is_empty(),
        "src/lib.rs and the headers disagree:\n{}",
        problems.join("\n")
    );
}

// MARK: - Enums and callback types

fn without_comments(text: &str) -> String {
    let mut code = String::new();
    let mut rest = text;
    while let Some(start) = rest.find("/*") {
        code.push_str(&rest[..start]);
        let end = rest[start..].find("*/").expect("block comment is closed");
        rest = &rest[start + end + 2..];
    }
    code.push_str(rest);
    code.lines()
        .map(|line| line.split("//").next().unwrap_or(""))
        .collect::<Vec<_>>()
        .join("\n")
}

/// `ActionUILogLevelError` -> `ACTIONUI_LOG_LEVEL_ERROR`.
fn rust_constant_name(c_name: &str) -> String {
    let mut name = String::from("ACTIONUI");
    for c in c_name.strip_prefix("ActionUI").unwrap_or(c_name).chars() {
        if c.is_ascii_uppercase() {
            name.push('_');
        }
        name.push(c.to_ascii_uppercase());
    }
    name
}

fn callback_type(name: &str, params: &[String], return_type: &str) -> String {
    let list = params.join(", ");
    if return_type.is_empty() {
        format!("type {name} = fn({list})")
    } else {
        format!("type {name} = fn({list}) -> {return_type}")
    }
}

/// The text between each occurrence of `keyword` and the `;` that ends the statement.
fn statements<'a>(code: &'a str, keyword: &str) -> Vec<&'a str> {
    let mut found = Vec::new();
    let mut rest = code;
    while let Some(start) = rest.find(keyword) {
        let after = &rest[start + keyword.len()..];
        let end = after.find(';').expect("statement ends with a semicolon");
        found.push(after[..end].trim());
        rest = &after[end + 1..];
    }
    found
}

/// Every enum, enum value and callback type in the C headers, as comparable text:
/// `type Name = enum`, `const NAME: Type = value`, `type Name = fn(type, ...) -> type`.
fn header_types(linked_dir: &Path) -> Signatures {
    let mut types = Signatures::new();
    for header in TYPE_HEADERS {
        let path = linked_dir.join(header);
        let text = fs::read_to_string(&path)
            .unwrap_or_else(|error| panic!("cannot read {}: {error}", path.display()));
        let code = without_comments(&text);
        for body in statements(&code, "typedef ") {
            if let Some(enum_body) = body.strip_prefix("enum") {
                let open = enum_body.find('{').expect("enum has a body");
                let close = enum_body.rfind('}').expect("enum has a body");
                let name = enum_body[close + 1..].trim();
                types.insert(name.to_string(), format!("type {name} = enum"));
                for entry in enum_body[open + 1..close].split(',') {
                    let entry = entry.trim();
                    if entry.is_empty() {
                        continue;
                    }
                    let (c_name, value) = entry.split_once('=').expect("enum value is written out");
                    let constant = rust_constant_name(c_name.trim());
                    types.insert(constant.clone(), format!("const {constant}: {name} = {}", value.trim()));
                }
            } else {
                // return_type (*Name)(parameters)
                let star = body.find("(*").expect("typedef is a function pointer");
                let name_end = star + body[star..].find(')').expect("typedef is a function pointer");
                let name = body[star + 2..name_end].trim();
                let params_text = body[name_end + 1..]
                    .trim()
                    .strip_prefix('(')
                    .and_then(|list| list.strip_suffix(')'))
                    .expect("function pointer has a parameter list")
                    .trim();
                let mut params = Vec::new();
                if params_text != "void" && !params_text.is_empty() {
                    for param in params_text.split(',') {
                        let (param_c_type, _) = split_trailing_identifier(param);
                        params.push(rust_type_for_c(param_c_type));
                    }
                }
                types.insert(name.to_string(), callback_type(name, &params, &rust_type_for_c(&body[..star])));
            }
        }
    }
    types
}

fn rust_types() -> Signatures {
    let code = without_comments(RUST_SOURCE);
    let mut types = Signatures::new();
    for body in statements(&code, "pub type ") {
        let (name, definition) = body.split_once('=').expect("type alias has a definition");
        let name = name.trim();
        let definition = definition.split_whitespace().collect::<Vec<_>>().join(" ");
        let text = if definition == "c_int" {
            // A C enum without negative values or a fixed type is 32 bits wide.
            format!("type {name} = enum")
        } else if let Some(function) = definition
            .strip_prefix("Option<unsafe extern \"C\" fn(")
            .and_then(|function| function.strip_suffix('>'))
        {
            let close = function.rfind(')').expect("function pointer has a parameter list");
            let params: Vec<String> = function[..close]
                .split(',')
                .map(|param| param.trim().to_string())
                .filter(|param| !param.is_empty())
                .collect();
            callback_type(name, &params, function[close + 1..].trim().trim_start_matches("->").trim())
        } else {
            format!("type {name} = {definition}")
        };
        types.insert(name.to_string(), text);
    }
    for body in statements(&code, "pub const ") {
        let (name, _) = body.split_once(':').expect("constant has a type");
        let text = body.split_whitespace().collect::<Vec<_>>().join(" ");
        types.insert(name.trim().to_string(), format!("const {text}"));
    }
    types
}

#[test]
fn types_match_the_c_headers() {
    let linked_dir = Path::new(LINKED_DIR);
    let in_headers = header_types(linked_dir);
    let in_rust = rust_types();

    assert!(
        in_headers.len() > 15,
        "only {} types and enum values found in the C headers under {}; the header format may have changed",
        in_headers.len(),
        linked_dir.display()
    );

    let problems = differences(&in_headers, &in_rust);
    assert!(
        problems.is_empty(),
        "src/lib.rs and the C headers disagree:\n{}",
        problems.join("\n")
    );
}

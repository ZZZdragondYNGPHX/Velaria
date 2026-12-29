//! Package validation and execution parse the same Boa program. Checking never evaluates it.
use boa_engine::{Context, JsResult, Script, Source};

fn skip_trivia(mut source: &str) -> &str {
    loop {
        source = source.trim_start_matches(|c: char| c.is_whitespace() || c == '\u{feff}');
        if let Some(comment) = source.strip_prefix("//") {
            source = comment
                .split_once(['\r', '\n', '\u{2028}', '\u{2029}'])
                .map_or("", |(_, rest)| rest);
        } else if let Some((_, rest)) = source.strip_prefix("/*").and_then(|s| s.split_once("*/")) {
            source = rest;
        } else {
            return source;
        }
    }
}

fn statement_first(source: &str) -> bool {
    let start = skip_trivia(source);
    ["\"use strict\"", "'use strict'"].iter().any(|prefix| {
        start.strip_prefix(prefix).is_some_and(|rest| {
            let rest = rest.trim_start_matches(|c: char| {
                (c.is_whitespace() || c == '\u{feff}')
                    && !matches!(c, '\r' | '\n' | '\u{2028}' | '\u{2029}')
            });
            rest.is_empty() || rest.starts_with([';', '\r', '\n', '\u{2028}', '\u{2029}'])
        })
    }) || start.strip_prefix("module.exports").is_some_and(|rest| {
        let rest = rest.trim_start();
        rest.starts_with('=') && !rest.starts_with("==")
    }) || ["const", "let", "var", "class"].iter().any(|keyword| {
        start
            .strip_prefix(keyword)
            .is_some_and(|rest| rest.starts_with(char::is_whitespace))
    }) || start
        .strip_prefix("function handle")
        .is_some_and(|rest| rest.starts_with('(') || rest.starts_with(char::is_whitespace))
}

pub fn parse(source: &str, context: &mut Context) -> JsResult<Script> {
    let mut parse = |body: &str| {
        let program = include_str!("script_api.js").replace("/*BODY*/", body);
        Script::parse(Source::from_bytes(&program), None, context)
    };
    // Many expressions also parse as statements, silently discarding the result.
    let expression_first = !statement_first(source);
    let mut attempt = |expression| {
        if expression {
            let body = source
                .rsplit_once(';')
                .filter(|(_, tail)| {
                    !tail.contains(['"', '\'', '`']) && skip_trivia(tail).is_empty()
                })
                .map_or(source, |(body, _)| body);
            parse(&format!("return ({body}\n);"))
        } else {
            parse(source)
        }
    };
    attempt(expression_first).or_else(|first| attempt(!expression_first).map_err(|_| first))
}

// Boa's recursive parser can exhaust the caller's stack even during import.
pub const SCRIPT_STACK_SIZE: usize = 8 << 20;

pub fn check(source: &str) -> std::result::Result<(), &'static str> {
    let source = source.to_owned();
    std::thread::Builder::new()
        .stack_size(SCRIPT_STACK_SIZE)
        .spawn(move || {
            parse(&source, &mut Context::default())
                .map(|_| ())
                .map_err(|_| "脚本语法错误")
        })
        .map_err(|_| "无法启动脚本线程")?
        .join()
        .map_err(|_| "脚本线程异常退出")?
}

#[test]
fn recognizes_declarations_after_comments() {
    assert!(statement_first(
        "const k = 1; function handle(e){return {n:e.n+k}}"
    ));
    assert!(statement_first(
        " // banner\n /* header */ function handle (e) {}"
    ));
}

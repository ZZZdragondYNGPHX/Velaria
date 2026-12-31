use super::*;
fn request(kind: ProviderKind, model: &str, messages: &[Message], p: &LlmProfile) -> Value {
    let p = LlmProfile {
        provider_kind: kind,
        model: model.into(),
        extra_body_json: String::new(),
        ..p.clone()
    };
    request::build(&p, messages, &[], false).unwrap()
}

#[test]
fn openai_routes_follow_host_effort_and_explicit_endpoint() {
    for (host, official) in [
        ("API.OPENAI.COM", true),
        ("api.openai.com.example.org", false),
    ] {
        for (model, reasoning_model) in [("gpt-4o", false), ("gpt-5.4", true)] {
            for effort in [
                None,
                Some(api::ReasoningEffort::None),
                Some(api::ReasoningEffort::High),
            ] {
                let auto = official && (effort.is_some() || reasoning_model);
                for (path, responses) in [
                    ("", auto),
                    ("/v1", auto),
                    ("/v1/chat/completions/", false),
                    ("/v1/responses/", true),
                ] {
                    let mut p = profile(OpenAiCompat, model);
                    p.base_url = format!("https://{host}{path}");
                    p.reasoning_effort = effort;
                    let provider = ChatProvider::new(p, Some("test".into())).unwrap();
                    let (expected, limit) = if responses {
                        ("/v1/responses", "max_output_tokens")
                    } else if reasoning_model || effort.is_some() {
                        ("/v1/chat/completions", "max_completion_tokens")
                    } else {
                        ("/v1/chat/completions", "max_tokens")
                    };
                    let endpoint = &provider.transport.endpoint;
                    assert_eq!(endpoint.path(), expected, "{host}{path} {model} {effort:?}");
                    assert_eq!(provider.uses_responses(), responses);
                    let (_, patch) = provider.completion_patch(Some(42), None).unwrap();
                    assert_eq!(patch[limit], 42);
                    let body = request::build(
                        provider.profile(),
                        &[],
                        &[spec()],
                        provider.uses_responses(),
                    )
                    .unwrap();
                    let expect_include = responses
                        && match effort {
                            Some(api::ReasoningEffort::None) => false,
                            Some(_) => true,
                            None => reasoning_model,
                        };
                    assert_eq!(
                        body.get("include").is_some(),
                        expect_include,
                        "{host}{path} {model} {effort:?}"
                    );
                }
            }
        }
    }
}

#[test]
fn responses_include_can_be_overridden() {
    let mut p = profile(OpenAiCompat, "gpt-5.4");
    p.reasoning_effort = Some(api::ReasoningEffort::High);
    p.extra_body_json = r#"{"include":[]}"#.into();
    let body = request::build(&p, &[], &[], true).unwrap();
    assert_eq!(body["include"], json!([]));
}

#[test]
fn openai_token_limit_without_reasoning_effort() {
    let p = LlmProfile {
        max_output_tokens: Some(2048),
        ..Default::default()
    };
    for model in [
        "gpt-5-mini",
        "openai/GPT-6.1-sol",
        "o1",
        "o3-mini",
        "o4-mini",
    ] {
        let body = request(OpenAiCompat, model, &[], &p);
        assert_eq!(body["max_completion_tokens"], 2048, "{model}");
        assert!(body.get("max_tokens").is_none());
    }
    let body = request(OpenAiCompat, "gpt-4o", &[], &p);
    assert_eq!(body["max_tokens"], 2048);
    assert!(body.get("max_completion_tokens").is_none());
}

#[test]
fn custom_auth_can_replace_the_vault_but_ordinary_headers_keep_it() {
    let mut profile = LlmProfile {
        name: "test".into(),
        model: "test".into(),
        base_url: "https://example.com".into(),
        extra_headers: [("X-Project".into(), "test".into())].into(),
        ..Default::default()
    };
    let transport = |p, secret| ChatProvider::new(p, secret).unwrap().transport;
    assert_eq!(
        transport(profile.clone(), Some("vault".into())).secret,
        "vault"
    );
    for key in ["AUTHORIZATION", "X-API-Key", "x-goog-api-key"] {
        profile.extra_headers = [(key.into(), "custom".into())].into();
        assert!(transport(profile.clone(), None).secret.is_empty());
        assert!(
            transport(profile.clone(), Some("vault".into()))
                .secret
                .is_empty()
        );
    }
}

#[test]
fn extra_parameters_merge_one_level_and_preserve_streaming() {
    let p = LlmProfile {
        max_output_tokens: Some(2048),
        extra_body_json: json!({"stream":false,"min_p":0.1,"model":"custom",
                "generationConfig":{"seed":42},"options":{"min_p":0.05}})
        .to_string(),
        ..Default::default()
    };
    for kind in [OpenAiCompat, Anthropic, Gemini, Ollama] {
        let mut body = request(kind, "base", &[], &p);
        merge_body(&mut body, p.extra_body().unwrap());
        assert_eq!(body["model"], "custom");
        assert_eq!(body["min_p"], 0.1);
        if kind == Gemini {
            assert!(body.get("stream").is_none());
            assert_eq!(
                body["generationConfig"],
                json!({"seed":42,"maxOutputTokens":2048})
            );
        } else {
            assert_eq!(body["stream"], true);
        }
        if kind == Ollama {
            assert_eq!(
                body["options"],
                json!({"min_p":0.05,"num_predict":2048,"num_ctx":128000})
            );
        }
    }
}

#[test]
fn sampling_is_native_to_each_protocol() {
    let mut p = LlmProfile {
        max_output_tokens: Some(2048),
        temperature: Some(0.5),
        top_p: Some(0.75),
        top_k: Some(32),
        frequency_penalty: Some(-0.25),
        presence_penalty: Some(1.0),
        thinking_budget: Some(1024),
        reasoning_effort: Some(api::ReasoningEffort::High),
        ..Default::default()
    };
    assert_eq!(
        request(OpenAiCompat, "m", &[], &p),
        json!({
            "model":"m","messages":[],"stream":true,"stream_options":{"include_usage":true},"max_completion_tokens":2048,
            "temperature":0.5,"top_p":0.75,"frequency_penalty":-0.25,
            "presence_penalty":1.0,"reasoning_effort":"high"
        })
    );
    assert_eq!(
        request(Gemini, "m", &[], &p)["generationConfig"],
        json!({
            "maxOutputTokens":2048,"temperature":0.5,"topP":0.75,"topK":32,
            "frequencyPenalty":-0.25,"presencePenalty":1.0,
            "thinkingConfig":{"thinkingLevel":"high","includeThoughts":true}
        })
    );
    assert_eq!(
        request(Ollama, "m", &[], &p)["options"],
        json!({
            "num_predict":2048,"num_ctx":128000,"temperature":0.5,"top_p":0.75,"top_k":32,
            "frequency_penalty":-0.25,"presence_penalty":1.0
        })
    );
    let body = request(Anthropic, "m", &[], &p);
    assert_eq!(
        body["thinking"],
        json!({"type":"enabled","budget_tokens":1024})
    );
    for key in [
        "temperature",
        "top_p",
        "top_k",
        "frequency_penalty",
        "presence_penalty",
        "reasoning_effort",
    ] {
        assert!(body.get(key).is_none());
    }
    p.thinking_budget = Some(0);
    assert_eq!(
        request(Gemini, "m", &[], &p)["generationConfig"]["thinkingConfig"],
        json!({"thinkingLevel":"high","includeThoughts":true})
    );
    let body = request(Anthropic, "m", &[], &p);
    assert_eq!(body["temperature"], 0.5);
    assert_eq!(body["top_k"], 32);
    assert!(body.get("thinking").is_none() && body.get("top_p").is_none());
    p.temperature = None;
    assert_eq!(request(Anthropic, "m", &[], &p)["top_p"], 0.75);
    assert_eq!(
        request(OpenAiCompat, "m", &[], &LlmProfile::default()),
        json!({
            "model":"m","messages":[],"stream":true,"stream_options":{"include_usage":true},"max_tokens":16384
        })
    );
}

#[test]
fn other_and_tool_finish_reasons() {
    use FinishReason::*;
    for (kind, raw, reason) in [
        (OpenAiCompat, "tool_calls", ToolCalls),
        (OpenAiCompat, "function_call", ToolCalls),
        (Anthropic, "tool_use", ToolCalls),
        (Anthropic, "pause_turn", Stop),
        (Ollama, "length", Length),
        (Ollama, "", Stop),
        (Gemini, "IMAGE_SAFETY", ContentFilter),
        (Gemini, "OTHER", Other),
    ] {
        assert_eq!(
            finish_reason(kind, &json!(raw), &LogContext::default()),
            Some(reason)
        );
    }
}

use crate::test_http::Server;
use tokio::io::AsyncWriteExt;

fn spec() -> Value {
    json!({"type":"function","function":{"name":"roll","description":"Roll","parameters":{"type":"object","properties":{}}}})
}

fn profile(kind: ProviderKind, model: &str) -> LlmProfile {
    LlmProfile {
        provider_kind: kind,
        name: "test".into(),
        model: model.into(),
        ..Default::default()
    }
}

async fn mock(mut p: LlmProfile, path: &str, mime: &str, body: &str) -> (ChatStream, Value) {
    let server = Server::new().await;
    p.base_url = format!("{}{path}", server.url);
    let provider = ChatProvider::new(p, None).unwrap();
    let token = CancellationToken::new();
    let messages = [
        Message::text("system", "instructions"),
        Message::text("user", "hi"),
    ];
    let tools = [spec()];
    let serve = async {
        let (mut socket, raw) = server.accept().await;
        let path = path.trim_end_matches('/');
        let query = if path.ends_with(":streamGenerateContent") {
            "?alt=sse"
        } else {
            ""
        };
        assert!(raw.starts_with(&format!("POST {path}{query} ")), "{raw}");
        Server::reply(&mut socket, 200, mime, body).await;
        serde_json::from_str(raw.split_once("\r\n\r\n").unwrap().1).unwrap()
    };
    let (result, request) =
        tokio::join!(provider.start_with_tools(&messages, &tools, &token), serve);
    (result.unwrap(), request)
}

async fn sse(p: LlmProfile, path: &str, events: Vec<Value>) -> (ChatStream, Value) {
    let body = events
        .iter()
        .map(|v| format!("data: {v}\n\n"))
        .collect::<String>();
    mock(p, path, "text/event-stream", &body).await
}

async fn drain(stream: &mut ChatStream) -> std::result::Result<ChatDelta, ProviderError> {
    let token = CancellationToken::new();
    let mut result = ChatDelta::default();
    while let Some(delta) = stream.next(&token).await? {
        result.content.push_str(&delta.content);
        result.thinking.push_str(&delta.thinking);
    }
    Ok(result)
}

#[tokio::test]
async fn chat_orders_interleaved_calls_replays_reasoning_and_reads_tail_usage() {
    let mut p = profile(OpenAiCompat, "deepseek-reasoner");
    p.extra_body_json = r#"{"stream_options":{"include_usage":false}}"#.into();
    let (mut stream,request) = sse(p.clone(),"/v1/chat/completions",vec![
        json!({"choices":[{"delta":{"reasoning_content":"先","tool_calls":[
            {"index":1,"id":"b","function":{"name":"second","arguments":"{"}},
            {"index":0,"id":"a","function":{"name":"ro","arguments":"{\"n\":"}}]}}]}),
        json!({"choices":[{"delta":{"reasoning_content":"查","tool_calls":[
            {"index":0,"function":{"name":"ll","arguments":"2}"}},
            {"index":1,"function":{"arguments":"}"}}]},"finish_reason":"tool_calls"}]}),
        json!({"choices":[],"usage":{"prompt_tokens":15,"completion_tokens":9,
            "prompt_tokens_details":{"cached_tokens":7},"completion_tokens_details":{"reasoning_tokens":6}}}),
    ]).await;
    assert_eq!(request["stream_options"]["include_usage"], false);
    assert_eq!(drain(&mut stream).await.unwrap().thinking, "先查");
    assert_eq!(stream.finish_reason(), Some(FinishReason::ToolCalls));
    assert_eq!(
        stream.usage(),
        TokenUsage {
            input_tokens: 15,
            cached_tokens: 7,
            output_tokens: 9,
            thinking_tokens: 6,
            cache_write_tokens: 0
        }
    );
    let m = stream.into_message();
    let reply = Message::tool(&m.tool_calls[0], "yes".into());
    let body = request::build(&p, &[m, reply], &[], false).unwrap();
    assert_eq!(body["messages"][0]["reasoning_content"], "先查");
    assert_eq!(
        body["messages"][0]["tool_calls"][0]["function"],
        json!({"name":"roll","arguments":"{\"n\":2}"})
    );
    assert_eq!(
        body["messages"][0]["tool_calls"][1]["function"]["arguments"],
        "{}"
    );
    assert_eq!(body["messages"][1]["tool_call_id"], "a");
}

#[tokio::test]
async fn responses_use_call_ids_and_final_items_without_duplicate_deltas() {
    let mut p = profile(OpenAiCompat, "gpt-5-mini");
    p.reasoning_effort = Some(api::ReasoningEffort::High);
    let call =
        json!({"type":"function_call","id":"fc","call_id":"call","name":"roll","arguments":"{}"});
    let reasoning =
        json!({"type":"reasoning","encrypted_content":"signed","summary":[{"text":"plan"}]});
    let (mut stream,body) = sse(p.clone(),"/v1/responses/",vec![
        json!({"type":"response.reasoning_summary_text.delta","output_index":0,"delta":"plan"}),
        json!({"type":"response.output_item.done","output_index":0,"item":reasoning}),
        json!({"type":"response.output_text.delta","output_index":1,"delta":"wait"}),
        json!({"type":"response.output_item.added","output_index":2,"item":{"type":"function_call","id":"fc","call_id":"call","name":"roll","arguments":""}}),
        json!({"type":"response.function_call_arguments.delta","output_index":2,"delta":"{"}),
        json!({"type":"response.function_call_arguments.delta","output_index":2,"delta":"}"}),
        json!({"type":"response.output_item.done","output_index":2,"item":call}),
        json!({"type":"response.completed","response":{"output":[reasoning,{"type":"message","content":[{"text":"wait"}]},call],
            "usage":{"input_tokens":10,"input_tokens_details":{"cached_tokens":5},"output_tokens":4,"output_tokens_details":{"reasoning_tokens":3}}}}),
    ]).await;
    assert_eq!(body["input"][0]["role"], "developer");
    assert_eq!(body["tools"][0]["name"], "roll");
    assert_eq!(body["reasoning"]["effort"], "high");
    assert_eq!(body["store"], false);
    assert_eq!(body["include"], json!(["reasoning.encrypted_content"]));
    assert_eq!(body["max_output_tokens"], 16384);
    assert!(body.get("messages").is_none());
    let output = drain(&mut stream).await.unwrap();
    assert_eq!(
        (output.content.as_str(), output.thinking.as_str()),
        ("wait", "plan")
    );
    assert_eq!(
        stream.usage(),
        TokenUsage {
            input_tokens: 10,
            cached_tokens: 5,
            output_tokens: 4,
            thinking_tokens: 3,
            cache_write_tokens: 0
        }
    );
    let m = stream.into_message();
    assert_eq!(m.tool_calls.len(), 1);
    let reply = Message::tool(&m.tool_calls[0], "ok".into());
    let input = &request::build(&p, &[m, reply], &[], true).unwrap()["input"];
    assert_eq!(input[0], reasoning);
    assert_eq!(input[2]["arguments"], "{}");
    assert_eq!(
        input[3],
        json!({"type":"function_call_output","call_id":"call","output":"ok"})
    );
}

#[tokio::test]
async fn anthropic_signed_thinking_multiple_blocks_and_cumulative_usage() {
    let p = profile(Anthropic, "claude-sonnet-4");
    let (mut stream,body) = sse(p.clone(),"/v1/messages",vec![
        json!({"type":"message_start","message":{"usage":{"input_tokens":5,"cache_read_input_tokens":11,"cache_creation_input_tokens":4,"output_tokens":1}}}),
        json!({"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}),
        json!({"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"idea"}}),
        json!({"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc"}}),
        json!({"type":"content_block_start","index":1,"content_block":{"type":"tool_use","name":"roll","id":"a","input":{}}}),
        json!({"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"n\":"}}),
        json!({"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"9}"}}),
        json!({"type":"content_block_start","index":2,"content_block":{"type":"tool_use","name":"roll","id":"b","input":{}}}),
        json!({"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":18}}),
        json!({"type":"message_stop"}),
    ]).await;
    assert_eq!(
        body["tools"][0]["input_schema"],
        spec()["function"]["parameters"]
    );
    assert_eq!(drain(&mut stream).await.unwrap().thinking, "idea");
    assert_eq!(
        stream.usage(),
        TokenUsage {
            input_tokens: 20,
            cached_tokens: 11,
            cache_write_tokens: 4,
            output_tokens: 18,
            thinking_tokens: 0
        }
    );
    let m = stream.into_message();
    let a = Message::tool(&m.tool_calls[0], "1".into());
    let b = Message::tool(&m.tool_calls[1], "2".into());
    let turns = &request::build(&p, &[m, a, b], &[spec()], false).unwrap()["messages"];
    assert_eq!(turns.as_array().unwrap().len(), 2);
    assert_eq!(turns[0]["content"][0]["signature"], "abc");
    assert_eq!(turns[0]["content"][1]["input"]["n"], 9);
    assert_eq!(turns[0]["content"][2]["input"], json!({}));
    assert_eq!(turns[1]["content"][1]["tool_use_id"], "b");
}

#[test]
fn only_claude_gets_up_to_three_explicit_breakpoints() {
    let mut messages = ["system", "system", "user", "assistant", "user", "assistant"]
        .map(|r| Message::text(r, "x"));
    for i in [0, 2, 3, 4] {
        messages[i].cache_control = true;
    }
    let mut p = profile(Anthropic, "anthropic/Claude-Sonnet-4");
    let body = request::build(&p, &messages, &[], false).unwrap();
    assert_eq!(body.to_string().matches("cache_control").count(), 3);
    assert_eq!(body["system"][0]["cache_control"]["type"], "ephemeral");
    assert!(body["system"][1].get("cache_control").is_none());
    for other in [
        "unknown", "gpt-5", "o1", "o3", "o4-mini", "gemini-3", "deepseek", "qwen", "llama", "glm",
        "minimax", "kimi", "moonshot", "mistral", "grok", "doubao", "seed",
    ] {
        assert!(!is_anthropic_cacheable_model(other));
        if other != "unknown" {
            assert!(!is_anthropic_cacheable_model(&format!("claude-{other}")));
        }
    }
    p.extra_body_json = r#"{"model":"deepseek"}"#.into();
    assert!(
        !request::build(&p, &messages, &[], false)
            .unwrap()
            .to_string()
            .contains("cache_control")
    );
    for kind in [OpenAiCompat, Gemini, Ollama] {
        assert!(
            !request(kind, "claude", &messages, &p)
                .to_string()
                .contains("cache_control")
        );
    }
}

#[test]
fn gemini_omits_only_empty_object_parameters() {
    let tools = [
        spec(),
        json!({"function":{"name":"now","description":"Time","parameters":{"type":"object"}}}),
        json!({"function":{"name":"bare","description":"Bare","parameters":{}}}),
        json!({"function":{"name":"lookup","description":"Lookup","parameters":{"type":"object","properties":{"key":{"type":"string"}},"required":["key"]}}}),
    ];
    let body = request::build(&profile(Gemini, "gemini-3-flash"), &[], &tools, false).unwrap();
    assert_eq!(
        body["tools"][0]["functionDeclarations"],
        json!([
            {"name":"roll","description":"Roll"},
            {"name":"now","description":"Time"},
            {"name":"bare","description":"Bare"},
            tools[3]["function"]
        ])
    );
}

#[tokio::test]
async fn gemini_calls_and_signatures_round_trip_with_usage() {
    let p = profile(Gemini, "gemini-3-flash");
    let (mut stream,body) = sse(p.clone(),"/v1beta/models/gemini-3-flash:streamGenerateContent",vec![
        json!({"candidates":[{"content":{"parts":[
            {"thought":true,"text":"plan"},
            {"functionCall":{"id":"a","name":"roll","args":{"n":1}},"thoughtSignature":"signed"},
            {"function_call":{"id":"b","name":"roll","args":{"n":2}},"thought_signature":"signed2"}
        ]},"finishReason":"STOP"}]}),
        json!({"usageMetadata":{"promptTokenCount":20,"cachedContentTokenCount":10,"candidatesTokenCount":4,"thoughtsTokenCount":6}}),
    ]).await;
    assert_eq!(
        body["tools"][0]["functionDeclarations"][0],
        json!({"name":"roll","description":"Roll"})
    );
    assert_eq!(drain(&mut stream).await.unwrap().thinking, "plan");
    assert_eq!(stream.finish_reason(), Some(FinishReason::ToolCalls));
    assert_eq!(
        stream.usage(),
        TokenUsage {
            input_tokens: 20,
            cached_tokens: 10,
            cache_write_tokens: 0,
            output_tokens: 10,
            thinking_tokens: 6
        }
    );
    let mut m = stream.into_message();
    let a = Message::tool(&m.tool_calls[0], r#"{"value":1}"#.into());
    let b = Message::tool(&m.tool_calls[1], "result".into());
    let turns = &request::build(&p, &[m.clone(), a, b], &[], false).unwrap()["contents"];
    assert_eq!(turns[0]["parts"][0]["thoughtSignature"], "signed");
    assert_eq!(turns[0]["parts"][1]["thoughtSignature"], "signed2");
    assert_eq!(
        turns[1]["parts"][0]["functionResponse"]["response"]["value"],
        1
    );
    assert_eq!(turns[1]["parts"][1]["functionResponse"]["id"], "b");
    m.tool_calls[0].thought_signature = None;
    let body = request::build(&p, &[m], &[], false).unwrap();
    assert_eq!(
        body["contents"][0]["parts"][0]["thoughtSignature"],
        "skip_thought_signature_validator"
    );
}

#[test]
fn gemini_thinking_uses_supported_parameters() {
    let mut p = profile(Gemini, "gemini-2.5-pro");
    for b in [0, 1, 128, 2048] {
        p.thinking_budget = Some(b);
        let body = request::build(&p, &[], &[], false).unwrap();
        assert_eq!(
            body["generationConfig"]["thinkingConfig"]["thinkingBudget"],
            b.max(128)
        );
    }
    p.model = "models/gemini-3-flash".into();
    p.reasoning_effort = Some(api::ReasoningEffort::Medium);
    let body = request::build(&p, &[], &[], false).unwrap();
    assert_eq!(
        body["generationConfig"]["thinkingConfig"],
        json!({"thinkingLevel":"medium","includeThoughts":true})
    );
}

#[tokio::test]
async fn json_responses_share_stream_parsing() {
    for (kind, path, response) in [
        (
            Gemini,
            "/v1beta/models/test:streamGenerateContent",
            json!({"candidates":[{"content":{"parts":[{"text":"ok"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":7,"candidatesTokenCount":5}}),
        ),
        (
            Anthropic,
            "/v1/messages",
            json!({"type":"message","content":[{"type":"text","text":"ok"}],"stop_reason":"end_turn","usage":{"input_tokens":7,"output_tokens":5}}),
        ),
        (
            OpenAiCompat,
            "/v1/chat/completions",
            json!({"choices":[{"message":{"content":"ok"},"finish_reason":"stop"}],"usage":{"prompt_tokens":7,"completion_tokens":5}}),
        ),
        (
            OpenAiCompat,
            "/v1/responses",
            json!({"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"ok"}]}],"usage":{"input_tokens":7,"output_tokens":5}}),
        ),
    ] {
        let (mut stream, _) = mock(
            profile(kind, "test"),
            path,
            "application/json",
            &response.to_string(),
        )
        .await;
        assert_eq!(drain(&mut stream).await.unwrap().content, "ok");
        assert_eq!(stream.finish_reason(), Some(FinishReason::Stop));
        assert_eq!(
            stream.usage(),
            TokenUsage {
                input_tokens: 7,
                output_tokens: 5,
                ..Default::default()
            }
        );
    }
}

#[test]
fn inline_tags_survive_every_split_and_partial_close() {
    let text = "前<想><think>甲</think>中<thinking>乙</thinking>后<think>丙</th";
    for (i, _) in text.char_indices() {
        let mut inline = InlineReasoning::default();
        let mut out = ChatDelta::default();
        for piece in [&text[..i], &text[i..]] {
            let part = inline.split(ChatDelta {
                content: piece.into(),
                ..Default::default()
            });
            out.content.push_str(&part.content);
            out.thinking.push_str(&part.thinking);
        }
        let tail = inline.flush().unwrap();
        out.thinking.push_str(&tail.thinking);
        assert_eq!(out.content, "前<想>中后");
        assert_eq!(out.thinking, "甲乙丙</th");
    }
}

#[tokio::test]
async fn missing_reason_and_protocol_failure_preserve_output() {
    for end in ["", "\n\ndata: [DONE]\n\n", "\n\ndata: invalid\n\n"] {
        let body = format!(
            "data: {}{end}",
            json!({"choices":[{"delta":{"content":"<thinking>想</thinking>信<thi"}}]})
        );
        let (mut stream, _) = mock(
            profile(OpenAiCompat, "test"),
            "/v1/chat/completions",
            "text/event-stream",
            &body,
        )
        .await;
        let result = drain(&mut stream).await;
        if !end.contains("[DONE]") {
            let err = result.unwrap_err();
            assert_eq!(err.error.code, "provider.protocol");
            assert_eq!(err.partial_content, "信<thi");
            assert_eq!(err.partial_thinking, "想");
        } else {
            assert_eq!(result.unwrap().content, "信<thi");
            assert_eq!(stream.finish_reason(), Some(FinishReason::Length));
        }
    }
}

#[tokio::test]
async fn auth_status_takes_precedence_over_quota_text_even_for_custom_headers() {
    for (code, body, expected) in [
        (402, "", "provider.quota"),
        (401, "insufficient_quota", "provider.auth"),
        (403, "Credit balance exhausted", "provider.auth"),
        (403, "bad key", "provider.auth"),
    ] {
        let server = Server::new().await;
        let mut p = profile(OpenAiCompat, "test");
        p.base_url = server.url.clone();
        p.extra_headers.insert("x-api-key".into(), "custom".into());
        let provider = ChatProvider::new(p, None).unwrap();
        let token = CancellationToken::new();
        let serve = async {
            let (mut socket, _) = server.accept().await;
            Server::reply(&mut socket, code, "application/json", body).await;
        };
        let (result, ()) = tokio::join!(provider.start(&[], &token), serve);
        assert_eq!(result.err().unwrap().code, expected);
    }
}

#[test]
fn retry_after_accepts_seconds_and_http_dates_only() {
    let now = std::time::UNIX_EPOCH + Duration::from_secs(1_700_000_000);
    let date = |seconds| httpdate::fmt_http_date(now + Duration::from_secs(seconds));
    assert_eq!(retry_after_ms(&date(2), now), Some(2000));
    assert_eq!(retry_after_ms(&date(120), now), Some(60_000));
    assert_eq!(
        retry_after_ms(&date(0), now + Duration::from_secs(2)),
        Some(0)
    );
    assert_eq!(retry_after_ms(" 3 ", now), Some(3000));
    for invalid in ["", "-1", "+1", "3.5", "later"] {
        assert_eq!(retry_after_ms(invalid, now), None);
    }
}

#[tokio::test]
async fn short_retry_happens_once_and_preserves_status_alongside_request_id() {
    for (status, delay, minimum) in [(429, "1", 1000), (500, "bad", 600), (503, "0", 600)] {
        let server = Server::new().await;
        let mut p = profile(OpenAiCompat, "test");
        p.base_url = server.url.clone();
        let provider = ChatProvider::new(p, None).unwrap();
        let token = CancellationToken::new();
        let serve = async {
            let (mut socket, first) = server.accept().await;
            let start = Instant::now();
            Server::reply(
                &mut socket,
                status,
                &format!("text/plain\r\nRetry-After: {delay}"),
                "Quota exceeded for requests per minute",
            )
            .await;
            let (mut socket, second) = server.accept().await;
            assert!(start.elapsed() >= Duration::from_millis(minimum));
            assert_eq!(first, second);
            Server::reply(
                &mut socket,
                429,
                "text/plain\r\nRetry-After: 2\r\nX-Request-Id: req-1",
                "slow down",
            )
            .await;
            server.accept().await
        };
        let err = tokio::select! {
            result = provider.start(&[], &token) => result.err().unwrap(),
            _ = serve => panic!("unexpected third attempt"),
            _ = tokio::time::sleep(Duration::from_secs(5)) => panic!("retry timed out"),
        };
        assert_eq!(err.code, "provider.rate_limit");
        assert_eq!(err.details.as_deref(), Some("request_id=req-1"));
        assert_eq!(json!(err)["httpStatus"], 429);
        assert_eq!(json!(err)["retryAfterMs"], 2000);
    }
}

#[tokio::test]
async fn quota_filter_and_long_delays_fail_without_retry() {
    for (status, delay, body, code) in [
        (
            429,
            1,
            r#"{"error":{"code":"quota_exhausted","message":"rate limit"}}"#,
            "provider.quota",
        ),
        (
            429,
            1,
            r#"{"error":{"type":"insufficient_quota"}}"#,
            "provider.quota",
        ),
        (429, 1, "额度已用尽", "provider.quota"),
        (429, 1, "额度不足", "provider.quota"),
        (429, 1, "insufficient_quota", "provider.quota"),
        (
            500,
            1,
            "content_policy_violation",
            "provider.content_filter",
        ),
        (429, 4, "too many requests", "provider.rate_limit"),
        (429, 4, "Quota exceeded (RPM)", "provider.rate_limit"),
        (429, 4, "每分钟请求额度已用尽", "provider.rate_limit"),
        (503, 90, "busy", "provider.uncertain"),
        (400, 0, "invalid", "provider.rejected"),
    ] {
        let server = Server::new().await;
        let mut p = profile(OpenAiCompat, "test");
        p.base_url = server.url.clone();
        let provider = ChatProvider::new(p, None).unwrap();
        let token = CancellationToken::new();
        let serve = async {
            let (mut socket, _) = server.accept().await;
            Server::reply(
                &mut socket,
                status,
                &format!("text/plain\r\nRetry-After: {delay}"),
                body,
            )
            .await;
            server.accept().await
        };
        let err = tokio::select! {
            result = provider.start(&[], &token) => result.err().unwrap(),
            _ = serve => panic!("unexpected retry for {code}"),
            _ = tokio::time::sleep(Duration::from_secs(2)) => panic!("long wait for {code}"),
        };
        assert_eq!(err.code, code);
        assert_eq!(err.http_status, Some(status));
        assert_eq!(err.retry_after_ms, Some(delay.min(60) * 1000));
    }
}

#[tokio::test]
async fn send_timeout_before_headers_retries_once() {
    let server = Server::new().await;
    let mut p = profile(OpenAiCompat, "test");
    p.base_url = server.url.clone();
    let provider = ChatProvider::new(p, None).unwrap();
    let token = CancellationToken::new();
    let serve = async {
        let (_held, _) = server.accept().await;
        tokio::time::pause();
        tokio::time::advance(FIRST).await;
        tokio::time::resume();
        let (mut socket, _) = server.accept().await;
        Server::reply(&mut socket, 200, "text/event-stream", "data: [DONE]\n\n").await;
    };
    let (result, ()) = tokio::join!(provider.start(&[], &token), serve);
    result.unwrap();
}

#[tokio::test]
async fn cancel_aborts_retry_delay() {
    let server = Server::new().await;
    let mut p = profile(OpenAiCompat, "test");
    p.base_url = server.url.clone();
    let provider = ChatProvider::new(p, None).unwrap();
    let token = CancellationToken::new();
    let serve = async {
        let (mut socket, _) = server.accept().await;
        Server::reply(&mut socket, 503, "text/plain\r\nRetry-After: 3", "busy").await;
        tokio::time::sleep(Duration::from_millis(50)).await;
        token.cancel();
        server.accept().await
    };
    tokio::select! {
        result = provider.start(&[], &token) => assert_eq!(result.err().unwrap().code, "job.cancelled"),
        _ = serve => panic!("retried after cancellation"),
        _ = tokio::time::sleep(Duration::from_secs(1)) => panic!("cancellation stalled"),
    }
}

async fn held_stream(body: &str) -> (ChatStream, tokio::net::TcpStream) {
    let server = Server::new().await;
    let mut p = profile(OpenAiCompat, "test");
    p.base_url = server.url.clone();
    let provider = ChatProvider::new(p, None).unwrap();
    let token = CancellationToken::new();
    let serve = async {
        let (mut socket, _) = server.accept().await;
        socket.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n{body}").as_bytes()).await.unwrap();
        socket
    };
    let (result, socket) = tokio::join!(provider.start(&[], &token), serve);
    (result.unwrap(), socket)
}

#[tokio::test]
async fn virtual_clock_distinguishes_first_output_idle_and_finish_grace() {
    assert_eq!(FIRST, Duration::from_secs(300));
    assert_eq!(IDLE, Duration::from_secs(300));
    for (finish, wait) in [("none", FIRST), ("idle", IDLE), ("stop", GRACE)] {
        let frame = match finish {
            "none" => ": keepalive\n\n".into(),
            "idle" => format!(
                "data: {}\n\n",
                json!({"choices":[{"delta":{"content":"ok"}}]})
            ),
            _ => format!(
                "data: {}\n\ndata: {}\n\n",
                json!({"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}),
                json!({"choices":[],"usage":{"completion_tokens":7}})
            ),
        };
        let (mut stream, _socket) = held_stream(&frame).await;
        if finish != "none" {
            assert_eq!(
                stream
                    .next(&CancellationToken::new())
                    .await
                    .unwrap()
                    .unwrap()
                    .content,
                "ok"
            );
        }
        tokio::time::pause();
        let start = Instant::now();
        let result = drain(&mut stream).await;
        let elapsed = start.elapsed();
        assert!(
            elapsed.abs_diff(wait) < Duration::from_secs(1),
            "{finish} took {elapsed:?}"
        );
        if finish == "stop" {
            assert!(result.is_ok());
            assert_eq!(stream.finish_reason(), Some(FinishReason::Stop));
            assert_eq!(stream.usage().output_tokens, 7);
        } else {
            let error = result.unwrap_err();
            assert_eq!(error.error.code, "provider.uncertain");
            assert_eq!(
                error.partial_content,
                if finish == "idle" { "ok" } else { "" }
            );
        }
        tokio::time::resume();
    }
}

#[tokio::test]
async fn broken_transport_returns_the_already_delivered_text() {
    let server = Server::new().await;
    let mut p = profile(OpenAiCompat, "test");
    p.base_url = server.url.clone();
    let provider = ChatProvider::new(p, None).unwrap();
    let token = CancellationToken::new();
    let serve = async {
        let (mut socket, _) = server.accept().await;
        let frame = json!({"choices":[{"delta":{"content":"半封信","reasoning_content":"想"}}]});
        socket.write_all(format!("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: 9999\r\n\r\ndata: {frame}\n\n").as_bytes()).await.unwrap();
        socket
    };
    let (stream, socket) = tokio::join!(provider.start(&[], &token), serve);
    let mut stream = stream.unwrap();
    assert_eq!(
        stream.next(&token).await.unwrap().unwrap().content,
        "半封信"
    );
    drop(socket);
    let error = tokio::select! {
        result = stream.next(&token) => result.unwrap_err(),
        _ = server.accept() => panic!("retried after receiving prose and reasoning"),
    };
    assert_eq!(error.error.code, "provider.uncertain");
    assert_eq!(error.partial_content, "半封信");
    assert_eq!(error.partial_thinking, "想");
}

#[tokio::test]
async fn eof_with_thinking_and_tools_is_an_error() {
    let (mut stream, _) = sse(
        profile(OpenAiCompat, "test"),
        "/v1/chat/completions",
        vec![
            json!({"choices":[{"delta":{"reasoning_content":"想","tool_calls":[
                {"index":0,"id":"a","function":{"name":"roll","arguments":"{}"}}
            ]}}]}),
        ],
    )
    .await;
    let error = drain(&mut stream).await.unwrap_err();
    assert_eq!(error.error.code, "provider.protocol");
    assert_eq!(error.partial_thinking, "想");
    assert_eq!(stream.finish_reason(), None);
}

#[tokio::test]
async fn ollama_calls_use_object_arguments_and_tool_name() {
    let p = profile(Ollama, "test");
    let body = format!(
        "{}\n{}\n",
        json!({"message":{"tool_calls":[{"function":{"name":"roll","arguments":{"n":2}}}]}}),
        json!({"done":true,"prompt_eval_count":13,"eval_count":8})
    );
    let (mut stream, _) = mock(p.clone(), "/api/chat", "application/x-ndjson", &body).await;
    drain(&mut stream).await.unwrap();
    assert_eq!(stream.finish_reason(), Some(FinishReason::ToolCalls));
    assert_eq!(stream.usage().input_tokens, 13);
    let m = stream.into_message();
    let reply = Message::tool(&m.tool_calls[0], "ok".into());
    let body = request::build(&p, &[m, reply], &[], false).unwrap();
    assert_eq!(
        body["messages"][0]["tool_calls"][0]["function"]["arguments"]["n"],
        2
    );
    assert_eq!(body["messages"][1]["tool_name"], "roll");
}

#[tokio::test]
async fn signed_text_and_reasoning_are_never_duplicated_into_prose() {
    let p = profile(Gemini, "test");
    let response = json!({"candidates":[{"content":{"parts":[
        {"text":"a"},{"text":"b","thoughtSignature":"sig"},{"text":"c"}
    ]},"finishReason":"STOP"}]});
    let (mut stream, _) = mock(
        p.clone(),
        "/v1beta/models/test:streamGenerateContent",
        "application/json",
        &response.to_string(),
    )
    .await;
    assert_eq!(drain(&mut stream).await.unwrap().content, "abc");
    let body = request::build(&p, &[stream.into_message()], &[], false).unwrap();
    assert_eq!(
        body["contents"][0]["parts"],
        response["candidates"][0]["content"]["parts"]
    );

    let (mut stream,_) = sse(profile(OpenAiCompat,"o3"),"/v1/responses", vec![
        json!({"type":"response.completed","response":{"output":[
            {"type":"reasoning","id":"rs_1","summary":[{"text":"summary"}],"content":[{"type":"reasoning_text","text":"private"}]},
            {"type":"reasoning","id":"rs_2","encrypted_content":"","summary":[{"text":" only"}]},
            {"type":"message","content":[{"text":"answer"}]}
        ]}})
    ]).await;
    let result = drain(&mut stream).await.unwrap();
    assert_eq!(result.content, "answer");
    assert_eq!(result.thinking, "summary only");
    assert!(stream.into_message().reasoning_blocks.is_empty());
}

#[tokio::test]
async fn idle_deadline_ignores_heartbeats_and_empty_frames() {
    let (mut stream, mut socket) =
        held_stream("data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n\n").await;
    let cancel = CancellationToken::new();
    stream.next(&cancel).await.unwrap().unwrap();
    tokio::time::pause();
    let start = Instant::now();
    let heartbeats = async {
        loop {
            tokio::time::sleep(Duration::from_secs(10)).await;
            socket
                .write_all(b": keep-alive\n\ndata:\n\ndata: {}\n\n")
                .await
                .unwrap();
        }
    };
    tokio::select! {
        result = drain(&mut stream) => {
            let error = result.unwrap_err();
            assert_eq!(error.error.code, "provider.uncertain");
            assert_eq!(error.partial_content, "ok");
            assert!(start.elapsed().abs_diff(IDLE) < Duration::from_secs(1));
        }
        _ = heartbeats => unreachable!(),
        _ = tokio::time::sleep(IDLE + Duration::from_secs(5)) => panic!("heartbeat extended timeout"),
    }
}

#[tokio::test]
async fn done_without_reason_does_not_confirm_tool_calls() {
    let frame = json!({"choices":[{"delta":{"tool_calls":[{"id":"a","function":{"name":"roll_dice","arguments":"{}"}}]}}]});
    let (mut stream, _) = mock(
        profile(OpenAiCompat, "test"),
        "/v1/chat/completions",
        "text/event-stream",
        &format!("data: {frame}\n\ndata: [DONE]\n\n"),
    )
    .await;
    drain(&mut stream).await.unwrap();
    assert_eq!(stream.finish_reason(), Some(FinishReason::Length));
}

#[test]
fn multimodal_messages_preserve_protocol_shapes_and_cache_budget() {
    let mut m = Message::text("user", "look");
    let p = LlmProfile {
        provider_kind: OpenAiCompat,
        ..Default::default()
    };
    assert_eq!(
        request::build(&p, &[m.clone()], &[], false).unwrap()["messages"][0]["content"],
        "look"
    );
    m.cache_control = true;
    m.images.push(api::MessageImage {
        mime_type: "image/png".into(),
        base64: Some("AQID".into()),
        asset_id: None,
    });
    let messages = std::slice::from_ref(&m);
    let body = request::build(&p, messages, &[], false).unwrap();
    assert_eq!(
        body["messages"][0]["content"],
        json!([{"type":"text","text":"look"},{"type":"image_url","image_url":{"url":"data:image/png;base64,AQID"}}])
    );
    let body = request::build(&p, messages, &[], true).unwrap();
    assert_eq!(
        body["input"][0]["content"],
        json!([{"type":"input_text","text":"look"},{"type":"input_image","image_url":"data:image/png;base64,AQID"}])
    );
    let body = request(Anthropic, "claude", &vec![m.clone(); 4], &p);
    assert_eq!(
        body["messages"][0]["content"][1]["source"],
        json!({"type":"base64","media_type":"image/png","data":"AQID"})
    );
    assert_eq!(body.to_string().matches("cache_control").count(), 3);
    let body = request(Gemini, "gemini", messages, &p);
    assert_eq!(
        body["contents"][0]["parts"][1],
        json!({"inlineData":{"mimeType":"image/png","data":"AQID"}})
    );
    let body = request(Ollama, "test", messages, &p);
    assert_eq!(body["messages"][0]["images"], json!(["AQID"]));
}
#[test]
fn image_limits_are_decoded_bytes_across_all_messages() {
    use base64::{Engine as _, engine::general_purpose::STANDARD};
    let image = |size: usize| {
        let mut m = Message::text("user", "");
        m.images.push(api::MessageImage {
            mime_type: "image/webp".into(),
            base64: Some(STANDARD.encode(vec![0; size])),
            asset_id: None,
        });
        m
    };
    assert!(validate_images(&[image((8 << 20) + 1)]).is_err());
    let mut messages = vec![image(8 << 20), image(8 << 20), image(4 << 20)];
    validate_images(&messages).unwrap();
    messages.push(image(1));
    assert!(validate_images(&messages).is_err());
    let mut invalid = image(1);
    invalid.images[0].mime_type = "image/svg+xml".into();
    assert!(validate_images(&[invalid]).is_err());
}

#[test]
fn image_only_and_system_attachments_keep_images_without_empty_text_blocks() {
    let mut m = Message::text("user", "");
    m.images.push(api::MessageImage {
        mime_type: "image/png".into(),
        base64: Some("AQID".into()),
        asset_id: None,
    });
    let p = profile(OpenAiCompat, "demo");
    for (responses, key, kind) in [
        (false, "messages", "image_url"),
        (true, "input", "input_image"),
    ] {
        let body = request::build(&p, std::slice::from_ref(&m), &[], responses).unwrap();
        let parts = body[key][0]["content"].as_array().unwrap();
        assert_eq!(parts.len(), 1);
        assert_eq!(parts[0]["type"], kind);
    }
    m.role = "system";
    m.content = "instruction".into();
    let messages = std::slice::from_ref(&m);
    let body = request(Anthropic, "claude", messages, &p);
    assert_eq!(body["messages"][0]["role"], "user");
    assert_eq!(body["messages"][0]["content"][0]["type"], "image");
    assert_eq!(body["system"][0]["text"], "instruction");
    let body = request(Gemini, "gemini", messages, &p);
    assert_eq!(
        body["contents"][0]["parts"][0]["inlineData"]["data"],
        "AQID"
    );
    assert_eq!(body.to_string().matches("instruction").count(), 1);
}

#[test]
fn pseudo_gemini_uses_json_for_base_and_explicit_stream_endpoints() {
    for (base, expected) in [
        ("", "/v1beta/models/gemini-3-flash:generateContent"),
        (
            "/v1beta/models/pinned:streamGenerateContent",
            "/v1beta/models/pinned:generateContent",
        ),
    ] {
        let mut p = profile(Gemini, "gemini-3-flash");
        p.base_url = format!("http://localhost{base}");
        p.stream_mode = StreamMode::PseudoStream;
        let endpoint = ChatProvider::new(p, None).unwrap().transport.endpoint;
        assert_eq!(endpoint.path(), expected);
        assert_eq!(endpoint.query(), None);
    }
}

#[tokio::test]
async fn pseudo_stream_requests_and_complete_json_preserve_tool_calls() {
    for (kind, path, response) in [
        (
            OpenAiCompat,
            "/v1/chat/completions",
            json!({
                "choices":[{"message":{"content":"ok","reasoning_content":"plan",
                    "tool_calls":[{"id":"a","function":{"name":"roll","arguments":"{}"}}]},
                    "finish_reason":"tool_calls"}],"usage":{"prompt_tokens":7,"completion_tokens":5}
            }),
        ),
        (
            OpenAiCompat,
            "/v1/responses",
            json!({
                "status":"completed","output":[
                    {"type":"reasoning","summary":[{"text":"plan"}]},
                    {"type":"message","content":[{"type":"output_text","text":"ok"}]},
                    {"type":"function_call","call_id":"a","name":"roll","arguments":"{}"}
                ],"usage":{"input_tokens":7,"output_tokens":5}
            }),
        ),
        (
            Anthropic,
            "/v1/messages",
            json!({
                "type":"message","content":[{"type":"thinking","thinking":"plan"},
                    {"type":"text","text":"ok"},{"type":"tool_use","id":"a","name":"roll","input":{}}],
                "stop_reason":"tool_use","usage":{"input_tokens":7,"output_tokens":5}
            }),
        ),
        (
            Gemini,
            "/v1beta/models/gemini-3-flash:generateContent",
            json!({
                "candidates":[{"content":{"parts":[{"text":"plan","thought":true},{"text":"ok"},
                    {"functionCall":{"name":"roll","args":{}}}]},"finishReason":"STOP"}],
                "usageMetadata":{"promptTokenCount":7,"candidatesTokenCount":5}
            }),
        ),
        (
            Ollama,
            "/api/chat",
            json!({
                "message":{"content":"ok","thinking":"plan","tool_calls":[{"function":{"name":"roll","arguments":{}}}]},
                "done":true,"done_reason":"stop","prompt_eval_count":7,"eval_count":5
            }),
        ),
    ] {
        let mut p = profile(
            kind,
            if kind == Gemini {
                "gemini-3-flash"
            } else {
                "test"
            },
        );
        p.stream_mode = StreamMode::PseudoStream;
        p.reasoning_effort = Some(api::ReasoningEffort::Xhigh);
        p.extra_body_json = r#"{"stream":true}"#.into();
        if path.ends_with("/completions") {
            p.extra_body_json = r#"{"stream":true,"stream_options":{"include_usage":true}}"#.into();
        }
        let (mut stream, body) = mock(
            p,
            path,
            "application/json",
            &serde_json::to_string_pretty(&response).unwrap(),
        )
        .await;
        assert!(body.get("stream_options").is_none());
        if kind == Gemini {
            assert!(body.get("stream").is_none());
            assert_eq!(
                body["generationConfig"]["thinkingConfig"]["thinkingLevel"],
                "high"
            );
        } else {
            assert_eq!(body["stream"], false);
        }
        if kind == OpenAiCompat {
            let effort = if path.ends_with("/responses") {
                &body["reasoning"]["effort"]
            } else {
                &body["reasoning_effort"]
            };
            assert_eq!(effort, "xhigh");
        }
        assert!(!body["tools"].as_array().unwrap().is_empty());
        let part = drain(&mut stream).await.unwrap();
        assert_eq!(part.content, "ok");
        assert_eq!(part.thinking, "plan");
        assert_eq!(stream.finish_reason(), Some(FinishReason::ToolCalls));
        assert_eq!(stream.usage().input_tokens, 7);
        assert_eq!(stream.usage().output_tokens, 5);
        let message = stream.into_message();
        assert_eq!(message.tool_calls.len(), 1);
        assert_eq!(message.tool_calls[0].name, "roll");
        assert_eq!(message.tool_calls[0].arguments_raw, "{}");
    }
}

#[test]
fn chat_routes_keep_provider_prefixes_and_query() {
    let mut p = profile(OpenAiCompat, "demo");
    for path in [
        "",
        "/v1",
        "/v1/",
        "/api/v3",
        "/api/paas/v4",
        "/compatible-mode/v1",
        "/api/v1",
        "/v1beta/openai",
    ] {
        p.base_url = format!(" https://emrank.tech{path}?api-version=2024-10-21 ");
        let prefix = if path.is_empty() {
            "/v1"
        } else {
            path.trim_end_matches('/')
        };
        assert_eq!(
            resolve_chat_endpoint(&p).unwrap().as_str(),
            format!("https://emrank.tech{prefix}/chat/completions?api-version=2024-10-21")
        );
    }
    for (kind, base, expected) in [
        (Anthropic, "", "/v1/messages"),
        (Anthropic, "/custom/messages/", "/custom/messages"),
        (Ollama, "", "/api/chat"),
        (Ollama, "/custom/chat/", "/custom/chat"),
        (
            Gemini,
            "",
            "/v1beta/models/demo:streamGenerateContent?alt=sse",
        ),
        (
            Gemini,
            "/models/pinned?api-version=1",
            "/models/pinned:streamGenerateContent?api-version=1&alt=sse",
        ),
        (
            Gemini,
            "/models/x:generateContent/",
            "/models/x:streamGenerateContent?alt=sse",
        ),
        (
            Gemini,
            "/x:streamGenerateContent?alt=json#",
            "/x:streamGenerateContent?alt=json",
        ),
        (
            Gemini,
            "/x:streamGenerateContent?x=1#",
            "/x:streamGenerateContent?x=1&alt=sse",
        ),
        (Gemini, "/x:generateContent#", "/x:generateContent"),
    ] {
        p.provider_kind = kind;
        p.base_url = format!("https://gw.example{base}");
        assert_eq!(
            resolve_chat_endpoint(&p).unwrap().as_str(),
            format!("https://gw.example{expected}")
        );
    }
    for kind in [OpenAiCompat, Anthropic, Gemini, Ollama] {
        p.provider_kind = kind;
        p.base_url = " https://gw.example/custom/%2F/?x=1&x=2# ".into();
        assert_eq!(
            resolve_chat_endpoint(&p).unwrap().as_str(),
            "https://gw.example/custom/%2F/?x=1&x=2"
        );
    }
}

#[test]
fn gemini_transport_owns_alt_except_on_direct_endpoints() {
    let mut p = profile(Gemini, "demo");
    for query in ["route=alpha&alt=sse", "alt=json&route=alpha&%61lt=sse"] {
        p.base_url = format!("https://gw.example/v1beta/models/demo:streamGenerateContent?{query}");
        p.stream_mode = StreamMode::PseudoStream;
        assert_eq!(
            resolve_chat_endpoint(&p).unwrap().as_str(),
            "https://gw.example/v1beta/models/demo:generateContent?route=alpha"
        );
        p.stream_mode = StreamMode::Streaming;
        assert_eq!(
            resolve_chat_endpoint(&p).unwrap().as_str(),
            "https://gw.example/v1beta/models/demo:streamGenerateContent?route=alpha&alt=sse"
        );
    }
    p.base_url = "https://gw.example/models/demo?alt=sse".into();
    p.stream_mode = StreamMode::PseudoStream;
    assert_eq!(resolve_chat_endpoint(&p).unwrap().query(), None);
}

#[test]
fn reasoning_effort_auto_off_and_levels_follow_protocol() {
    use api::ReasoningEffort as E;
    for (effort, wire, level) in [
        (None, None, None),
        (Some(E::None), Some("none"), Some("minimal")),
        (Some(E::Low), Some("low"), Some("low")),
        (Some(E::Medium), Some("medium"), Some("medium")),
        (Some(E::High), Some("high"), Some("high")),
        (Some(E::Xhigh), Some("xhigh"), Some("high")),
    ] {
        let mut p = profile(OpenAiCompat, "demo");
        p.reasoning_effort = effort;
        let chat = request::build(&p, &[], &[], false).unwrap();
        let responses = request::build(&p, &[], &[], true).unwrap();
        assert_eq!(
            chat.get("reasoning_effort"),
            wire.map(|w| json!(w)).as_ref()
        );
        assert_eq!(
            responses.pointer("/reasoning/effort"),
            wire.map(|w| json!(w)).as_ref()
        );
        if effort.is_none() {
            assert!(responses.get("reasoning").is_none());
        }
        let modern = if effort == Some(E::None) {
            Some("minimal")
        } else {
            wire
        };
        for (model, level) in [
            ("gemini-3.8-flash", level),
            ("pg-gemini-3.8-flash", level),
            ("pg-gemini-4-carbon", modern),
            ("gemini-helium", modern),
            ("other", modern),
        ] {
            let config = &request(Gemini, model, &[], &p)["generationConfig"];
            assert_eq!(
                config.get("thinkingConfig"),
                level
                    .map(|l| json!({"thinkingLevel":l,"includeThoughts":l!="minimal"}))
                    .as_ref()
            );
        }
    }
    let mut p = profile(Gemini, "pg-gemini-3-pro");
    p.reasoning_effort = Some(E::Medium);
    assert_eq!(
        request::build(&p, &[], &[], false).unwrap()["generationConfig"]["thinkingConfig"]["thinkingLevel"],
        "high"
    );
    p.model = "pg-gemini-2.5-pro".into();
    assert_eq!(
        request::build(&p, &[], &[], false).unwrap()["generationConfig"]["thinkingConfig"]["thinkingBudget"],
        8192
    );
    p.thinking_budget = Some(1);
    assert_eq!(
        request::build(&p, &[], &[], false).unwrap()["generationConfig"]["thinkingConfig"]["thinkingBudget"],
        128
    );
    p.reasoning_effort = Some(E::None);
    assert_eq!(
        request(Gemini, "pg-gemini-2.5-pro", &[], &p)["generationConfig"]["thinkingConfig"],
        json!({"thinkingBudget":0,"includeThoughts":false})
    );
    assert_eq!(
        request(Gemini, "other", &[], &p)["generationConfig"]["thinkingConfig"],
        json!({"thinkingLevel":"minimal","includeThoughts":false})
    );
}

#[test]
fn gemini_explicit_budget_without_effort_is_sent_unchanged() {
    for model in [
        "gemini-3-pro",
        "pg-gemini-4-carbon",
        "gemini-helium",
        "other",
    ] {
        let mut p = profile(Gemini, model);
        for b in [0, 1234] {
            p.thinking_budget = Some(b);
            assert_eq!(
                request(Gemini, model, &[], &p)["generationConfig"]["thinkingConfig"],
                json!({"thinkingBudget":b,"includeThoughts":b>0}),
                "{model}"
            );
        }
    }
}

#[test]
fn gemini_25_maps_effort_to_budget() {
    use api::ReasoningEffort as E;
    let mut p = profile(Gemini, "models/GEMINI-2.5-flash");
    for (effort, b) in [
        (E::None, 0),
        (E::Low, 1024),
        (E::Medium, 8192),
        (E::High, 16384),
        (E::Xhigh, 24576),
    ] {
        p.reasoning_effort = Some(effort);
        assert_eq!(
            request::build(&p, &[], &[], false).unwrap()["generationConfig"]["thinkingConfig"],
            json!({"thinkingBudget":b,"includeThoughts":b>0})
        );
    }
}

#[tokio::test]
async fn request_ids_cannot_echo_urls_or_queries_in_public_errors() {
    use crate::test_http::Server;
    use tokio::io::AsyncWriteExt;
    for id in [
        "https://upstream.example/path",
        "/v1/chat/completions?route=alpha",
        "x?secret",
    ] {
        let server = Server::new().await;
        let mut p = profile(OpenAiCompat, "demo");
        p.base_url.clone_from(&server.url);
        let provider = ChatProvider::new(p, None).unwrap();
        let serve = async {
            let (mut socket, _) = server.accept().await;
            socket.write_all(format!("HTTP/1.1 400 Bad Request\r\nX-Request-Id: {id}\r\nContent-Length: 0\r\n\r\n").as_bytes()).await.unwrap();
        };
        let cancel = CancellationToken::new();
        let (result, ()) = tokio::join!(provider.start(&[], &cancel), serve);
        let err = result.err().unwrap();
        assert_eq!(err.code, "provider.rejected");
        assert_eq!(err.details.as_deref(), Some("HTTP 400"));
    }
}

fn capture_request() -> (RequestLog, std::sync::mpsc::Receiver<String>) {
    let (tx, rx) = std::sync::mpsc::channel();
    (
        RequestLog {
            used: 0,
            step: 0,
            attempt: 0,
            safe_mode: false,
            hooks: String::new(),
            record: Box::new(move |summary, details| {
                tx.send(format!("{summary}\n{details}")).unwrap()
            }),
        },
        rx,
    )
}

#[tokio::test]
async fn json_escaped_credentials_are_hidden_in_requests_http_errors_and_sse() {
    let secret = r#"private"key\value"#;
    let echo = json!({"error":{"message":format!("echo {secret}")}});
    for sse in [false, true] {
        let server = Server::new().await;
        let mut p = profile(OpenAiCompat, "demo");
        p.base_url.clone_from(&server.url);
        for name in [
            "X-Auth",
            "X-Auth-User",
            "Ocp-Apim-Subscription-Key",
            "Cookie",
            "Set-Cookie",
            "Proxy-Authorization",
        ] {
            p.extra_headers
                .insert(name.into(), format!("private-{name}"));
        }
        p.extra_headers.insert("X-Project".into(), "demo".into());
        let provider = ChatProvider::new(p, Some(secret.into())).unwrap();
        let serve = async {
            let (mut socket, raw) = server.accept().await;
            assert!(raw.contains(&json!(secret).to_string()));
            if sse {
                Server::reply(
                    &mut socket,
                    200,
                    "text/event-stream",
                    &format!("data: {echo}\n\n"),
                )
                .await;
            } else {
                socket.write_all(format!("HTTP/1.1 400 Bad Request\r\nX-Auth: private-response\r\nOcp-Apim-Subscription-Key: private-subscription\r\nSet-Cookie: private-session\r\nProxy-Authorization: private-proxy\r\nX-Project: demo\r\nContent-Type: application/json\r\nCF-Ray: edge\r\nX-Request-Id: req-1\r\nConnection: close\r\n\r\n{echo}").as_bytes()).await.unwrap();
            }
        };
        let (log, request) = capture_request();
        let (tx, errors) = std::sync::mpsc::channel();
        let run =
            PROVIDER_DIAGNOSTIC.scope(Box::new(move |s| tx.send(s.to_owned()).unwrap()), async {
                let messages = [Message::text("user", secret)];
                let cancel = CancellationToken::new();
                let result = REQUEST_DIAGNOSTIC
                    .scope(log, provider.start(&messages, &cancel))
                    .await;
                if sse {
                    assert!(drain(&mut result.unwrap()).await.is_err());
                } else {
                    assert_eq!(result.err().unwrap().code, "provider.rejected");
                }
            });
        tokio::join!(run, serve);
        let request = request.try_recv().unwrap();
        assert!(
            request.contains("X-Project=demo") && request.contains(r#""content":"[REDACTED]""#),
            "{request}"
        );
        let error = errors.try_recv().unwrap();
        assert!(error.contains("echo [REDACTED]"), "{error}");
        assert!(!request.contains("private") && !error.contains("private"));
        if !sse {
            for header in [
                "content-type: application/json",
                "cf-ray: edge",
                "x-request-id: req-1",
                "x-project: demo",
            ] {
                assert!(error.contains(header), "{error}");
            }
        }
    }
}

#[tokio::test]
async fn request_log_folds_multiple_images_without_changing_wire_bytes() {
    use base64::{Engine as _, engine::general_purpose::STANDARD};
    let mut message = Message::text("user", "图片");
    for size in [4096, 8192] {
        message.images.push(api::MessageImage {
            mime_type: "image/png".into(),
            base64: Some(STANDARD.encode(vec![255; size])),
            asset_id: None,
        });
    }
    let messages = [message];
    for kind in [OpenAiCompat, Gemini, Anthropic, Ollama] {
        let server = Server::new().await;
        let mut p = profile(kind, "demo");
        p.base_url.clone_from(&server.url);
        let expected = request::build(&p, &messages, &[], false)
            .unwrap()
            .to_string();
        let provider = ChatProvider::new(p, None).unwrap();
        let (log, request) = capture_request();
        let cancel = CancellationToken::new();
        let serve = async {
            let (mut socket, raw) = server.accept().await;
            Server::reply(&mut socket, 200, "application/json", "{}").await;
            assert_eq!(raw.split_once("\r\n\r\n").unwrap().1, expected);
        };
        let (result, ()) = tokio::join!(
            REQUEST_DIAGNOSTIC.scope(log, provider.start(&messages, &cancel)),
            serve
        );
        result.unwrap();
        let log = request.try_recv().unwrap();
        assert!(log.contains(&format!("wireBytes={}", expected.len())));
        let body = log.split_once("\nbody: ").unwrap().1;
        assert!(body.len() < 1024 && body.contains("图片"), "{kind:?}");
        assert_eq!(body.matches("<binary: ~").count(), 2);
        serde_json::from_str::<Value>(body).unwrap();
    }
}

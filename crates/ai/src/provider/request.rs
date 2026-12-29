use super::*;

pub fn is_anthropic_cacheable_model(model: &str) -> bool {
    let name = model.to_ascii_lowercase();
    name.contains("claude")
        && ![
            "gpt", "o1", "o3", "o4", "gemini", "deepseek", "qwen", "llama", "glm", "minimax",
            "kimi", "moonshot", "mistral", "grok", "doubao", "seed",
        ]
        .iter()
        .any(|other| name.contains(other))
}

pub(super) fn developer_role(model: &str) -> bool {
    let name = model
        .rsplit('/')
        .next()
        .unwrap_or(model)
        .to_ascii_lowercase();
    ["o1", "o3", "o4", "gpt-5", "gpt-6", "gpt-7"]
        .iter()
        .any(|prefix| {
            name.strip_prefix(prefix)
                .is_some_and(|rest| rest.is_empty() || rest.starts_with(['-', '.']))
        })
}

fn openai_content(m: &Message, responses: bool) -> Value {
    if m.images.is_empty() {
        return json!(m.content);
    }
    let mut parts = Vec::new();
    if !m.content.is_empty() {
        parts.push(json!({"type":if responses {"input_text"} else {"text"},"text":m.content}));
    }
    parts.extend(m.images.iter().map(|image| {
        let url = format!(
            "data:{};base64,{}",
            image.mime_type,
            image.base64.as_deref().unwrap_or_default()
        );
        if responses {
            json!({"type":"input_image","image_url":url})
        } else {
            json!({"type":"image_url","image_url":{"url":url}})
        }
    }));
    parts.into()
}

fn chat_messages(messages: &[Message], developer: bool, ollama: bool) -> Result<Vec<Value>> {
    let mut turns = Vec::with_capacity(messages.len());
    for m in messages {
        let role = if developer && m.role == "system" {
            "developer"
        } else {
            m.role
        };
        let mut turn = json!({"role":role});
        turn["content"] = if ollama {
            json!(m.content)
        } else {
            openai_content(m, false)
        };
        if ollama && !m.images.is_empty() {
            turn["images"] = m.images.iter().map(|image| json!(image.base64)).collect();
        }
        if role == "tool" {
            if ollama {
                turn["tool_name"] = json!(m.name);
            } else {
                turn["tool_call_id"] = json!(m.tool_call_id);
            }
        }
        if let Some(thinking) = &m.reasoning_content {
            turn[if ollama {
                "thinking"
            } else {
                "reasoning_content"
            }] = json!(thinking);
        }
        if !m.tool_calls.is_empty() {
            let mut calls = vec![];
            for c in &m.tool_calls {
                let mut call = json!({"type":"function","function":{"name":c.name}});
                if ollama {
                    call["function"]["arguments"] = serde_json::from_str(&c.arguments_raw)?;
                } else {
                    call["id"] = json!(c.id);
                    call["function"]["arguments"] = json!(c.arguments_raw);
                }
                calls.push(call);
            }
            turn["tool_calls"] = calls.into();
        }
        turns.push(turn);
    }
    Ok(turns)
}

fn responses_input(messages: &[Message], developer: bool) -> Vec<Value> {
    let mut input = vec![];
    for m in messages {
        if m.role == "tool" {
            input.push(
                json!({"type":"function_call_output","call_id":m.tool_call_id,"output":m.content}),
            );
            continue;
        }
        input.extend_from_slice(&m.reasoning_blocks);
        if !m.content.is_empty() || !m.images.is_empty() || m.tool_calls.is_empty() {
            let role = if developer && m.role == "system" {
                "developer"
            } else {
                m.role
            };
            input.push(json!({"role":role,"content":openai_content(m,true)}));
        }
        for c in &m.tool_calls {
            input.push(json!({"type":"function_call","call_id":c.id,"name":c.name,"arguments":c.arguments_raw}));
        }
    }
    input
}

fn anthropic(model: &str, messages: &[Message], limit: u32) -> Result<Value> {
    let mut remaining = if is_anthropic_cacheable_model(model) {
        3
    } else {
        0
    };
    let mut mark = |m: &Message, block: &mut Value| {
        if m.cache_control && remaining > 0 {
            block["cache_control"] = json!({"type":"ephemeral"});
            remaining -= 1;
        }
    };
    let mut system = vec![];
    for m in messages
        .iter()
        .filter(|m| m.role == "system" && !m.content.is_empty())
    {
        let mut block = json!({"type":"text","text":m.content});
        mark(m, &mut block);
        system.push(block);
    }
    let mut turns: Vec<Value> = vec![];
    for m in messages
        .iter()
        .filter(|m| m.role != "system" || !m.images.is_empty())
    {
        if m.role == "tool" {
            let mut result =
                json!({"type":"tool_result","tool_use_id":m.tool_call_id,"content":m.content});
            mark(m, &mut result);
            if let Some(last) = turns
                .last_mut()
                .filter(|t| t["content"][0]["type"] == "tool_result")
            {
                last["content"].as_array_mut().unwrap().push(result);
            } else {
                turns.push(json!({"role":"user","content":[result]}));
            }
            continue;
        }
        let mut blocks = m.reasoning_blocks.clone();
        if m.role != "system" && !m.content.is_empty() {
            blocks.push(json!({"type":"text","text":m.content}));
        }
        blocks.extend(m.images.iter().map(|image|json!({"type":"image","source":{"type":"base64","media_type":image.mime_type,"data":image.base64}})));
        for c in &m.tool_calls {
            let input: Value = serde_json::from_str(&c.arguments_raw)?;
            blocks.push(json!({"type":"tool_use","id":c.id,"name":c.name,"input":input}));
        }
        if let Some(last) = blocks.last_mut() {
            // System instructions are text-only. Carry their attachments
            // in a user turn without duplicating the instruction or its mark.
            if m.role != "system" {
                mark(m, last);
            }
            turns.push(json!({"role":if m.role=="system" {"user"} else {m.role},"content":blocks}));
        }
    }
    if turns.last().is_none_or(|m| m["role"] != "user") {
        turns.push(json!({"role":"user","content":"请推进下一轮叙事，不代替玩家发言。"}));
    }
    Ok(json!({"model":model,"system":system,"messages":turns,"max_tokens":limit}))
}

fn gemini(messages: &[Message], limit: u32) -> Result<Value> {
    let mut system = vec![];
    let mut turns: Vec<Value> = vec![];
    for m in messages {
        if m.role == "system" {
            system.push(json!({"text":m.content}));
            if m.images.is_empty() {
                continue;
            }
        }
        if m.role == "tool" {
            let response = match serde_json::from_str::<Value>(&m.content) {
                Ok(value @ Value::Object(_)) => value,
                _ => json!({"result":m.content}),
            };
            let result =
                json!({"functionResponse":{"name":m.name,"id":m.tool_call_id,"response":response}});
            if let Some(last) = turns
                .last_mut()
                .filter(|t| t["parts"][0]["functionResponse"].is_object())
            {
                last["parts"].as_array_mut().unwrap().push(result);
            } else {
                turns.push(json!({"role":"user","parts":[result]}));
            }
            continue;
        }
        // Signed text is already present in the visible transcript. Restore its
        // original part boundary without sending the same text a second time.
        let mut parts = vec![];
        let mut rest = if m.role == "system" {
            ""
        } else {
            m.content.as_str()
        };
        for block in &m.reasoning_blocks {
            if block["thought"] != true
                && let Some(text) = block["text"].as_str().filter(|s| !s.is_empty())
                && let Some((before, after)) = rest.split_once(text)
            {
                if !before.is_empty() {
                    parts.push(json!({"text":before}));
                }
                rest = after;
            }
            parts.push(block.clone());
        }
        if !rest.is_empty() {
            parts.push(json!({"text":rest}));
        }
        parts.extend(
            m.images.iter().map(
                |image| json!({"inlineData":{"mimeType":image.mime_type,"data":image.base64}}),
            ),
        );
        for (index, c) in m.tool_calls.iter().enumerate() {
            let args: Value = serde_json::from_str(&c.arguments_raw)?;
            let mut part = json!({"functionCall":{"id":c.id,"name":c.name,"args":args}});
            // Only the first call in a parallel group requires a signature.
            if let Some(signature) = &c.thought_signature {
                part["thoughtSignature"] = json!(signature);
            } else if index == 0 {
                part["thoughtSignature"] = "skip_thought_signature_validator".into();
            }
            parts.push(part);
        }
        turns.push(json!({"role":if m.role=="assistant"{"model"}else{"user"},"parts":parts}));
    }
    let mut body = json!({"contents":turns,"generationConfig":{"maxOutputTokens":limit}});
    if !system.is_empty() {
        body["systemInstruction"] = json!({"parts":system});
    }
    Ok(body)
}

fn chat_limit_key(p: &LlmProfile, model: &str) -> &'static str {
    if developer_role(model) || p.reasoning_effort.is_some() {
        "max_completion_tokens"
    } else {
        "max_tokens"
    }
}

impl ChatProvider {
    pub fn completion_patch(
        &self,
        max_tokens: Option<u32>,
        temperature: Option<f32>,
    ) -> Result<(String, serde_json::Map<String, Value>)> {
        let p = &self.profile;
        let extra = p.extra_body().map_err(Error::invalid)?;
        let model = extra
            .get("model")
            .and_then(Value::as_str)
            .unwrap_or(&p.model);
        let mut patch = serde_json::Map::new();
        if let Some(limit) = max_tokens {
            let key = match p.provider_kind {
                Gemini => "maxOutputTokens",
                Ollama => "num_predict",
                OpenAiCompat if self.uses_responses() => "max_output_tokens",
                OpenAiCompat => chat_limit_key(p, model),
                _ => "max_tokens",
            };
            patch.insert(key.into(), json!(limit));
        }
        if let Some(t) = temperature {
            patch.insert("temperature".into(), json!(t));
        }
        if !patch.is_empty() && matches!(p.provider_kind, Gemini | Ollama) {
            let key = if p.provider_kind == Gemini {
                "generationConfig"
            } else {
                "options"
            };
            patch = [(key.into(), Value::Object(patch))].into_iter().collect();
        }
        Ok((model.to_owned(), patch))
    }

    pub fn strip_tools(body: &mut Value) -> bool {
        let Some(obj) = body.as_object_mut() else {
            return false;
        };
        let before = obj.len();
        for key in ["tools", "tool_choice", "toolConfig"] {
            obj.remove(key);
        }
        obj.len() != before
    }
}

// None explicitly disables tools, including declarations supplied by the profile.
pub(super) fn patched(
    p: &LlmProfile,
    messages: &[Message],
    tools: Option<&[Value]>,
    responses: bool,
    patches: &[serde_json::Map<String, Value>],
) -> Result<Value> {
    let mut body = build(p, messages, tools.unwrap_or_default(), responses)?;
    for patch in patches {
        merge_body(&mut body, patch.clone());
    }
    if tools.is_none() {
        ChatProvider::strip_tools(&mut body);
    }
    Ok(body)
}

pub(super) fn build(
    p: &LlmProfile,
    messages: &[Message],
    tools: &[Value],
    responses: bool,
) -> Result<Value> {
    let extra = p.extra_body().map_err(Error::invalid)?;
    let model = extra
        .get("model")
        .and_then(Value::as_str)
        .unwrap_or(&p.model);
    let kind = p.provider_kind;
    let developer = kind == OpenAiCompat && developer_role(model);
    let limit = p.output_limit();
    let mut body = match kind {
        OpenAiCompat if responses => {
            json!({"model":model,"input":responses_input(messages,developer),
            "store":false,"max_output_tokens":limit})
        }
        OpenAiCompat => {
            let limit_key = chat_limit_key(p, model);
            json!({"model":model,"messages":chat_messages(messages,developer,false)?,
                (limit_key):limit})
        }
        Anthropic => anthropic(model, messages, limit)?,
        Gemini => gemini(messages, limit)?,
        Ollama => json!({"model":model,"messages":chat_messages(messages,false,true)?,
            "options":{"num_predict":limit,"num_ctx":p.context_window}}),
    };
    let streaming = p.stream_mode == StreamMode::Streaming;
    if kind != Gemini {
        body["stream"] = json!(streaming);
    }
    if kind == OpenAiCompat && !responses && streaming {
        body["stream_options"] = json!({"include_usage":true});
    }
    if !tools.is_empty() {
        let functions = tools.iter().map(|spec| &spec["function"]);
        body["tools"] = match kind {
            Anthropic => functions
                .map(|f| {
                    json!({"name":f["name"],"description":f["description"],
                "input_schema":f["parameters"]})
                })
                .collect(),
            Gemini => {
                let declarations: Vec<_> = functions
                    .map(|f| {
                        let params = &f["parameters"];
                        let empty_params = params.as_object().is_some_and(|map| map.is_empty())
                            || (params["type"] == "object"
                                && match params.get("properties") {
                                    None => true,
                                    Some(props) => {
                                        props.as_object().is_some_and(|map| map.is_empty())
                                    }
                                });
                        if empty_params {
                            json!({"name":f["name"],"description":f["description"]})
                        } else {
                            f.clone()
                        }
                    })
                    .collect();
                json!([{"functionDeclarations":declarations}])
            }
            OpenAiCompat if responses => functions
                .map(|f| {
                    json!({"type":"function","name":f["name"],
                "description":f["description"],"parameters":f["parameters"],"strict":false})
                })
                .collect(),
            _ => json!(tools),
        };
    }
    sampling(&mut body, p, model, responses);
    merge_body(&mut body, extra);
    Ok(body)
}

fn sampling(body: &mut Value, p: &LlmProfile, model: &str, responses: bool) {
    let kind = p.provider_kind;
    if kind == Anthropic
        && let Some(b) = p.thinking_budget.filter(|&b| b > 0)
    {
        body["thinking"] = json!({"type":"enabled","budget_tokens":b});
        return;
    }
    let sampling = match kind {
        Gemini => &mut body["generationConfig"],
        Ollama => &mut body["options"],
        _ => body,
    };
    if let Some(v) = p.temperature {
        sampling["temperature"] = json!(v);
    }
    if let Some(v) = p.top_p
        && (kind != Anthropic || p.temperature.is_none())
    {
        sampling[if kind == Gemini { "topP" } else { "top_p" }] = json!(v);
    }
    if let Some(v) = p.top_k
        && kind != OpenAiCompat
    {
        sampling[if kind == Gemini { "topK" } else { "top_k" }] = json!(v);
    }
    if !responses && matches!(kind, OpenAiCompat | Gemini | Ollama) {
        if let Some(v) = p.frequency_penalty {
            sampling[if kind == Gemini {
                "frequencyPenalty"
            } else {
                "frequency_penalty"
            }] = json!(v);
        }
        if let Some(v) = p.presence_penalty {
            sampling[if kind == Gemini {
                "presencePenalty"
            } else {
                "presence_penalty"
            }] = json!(v);
        }
    }
    if kind == Gemini {
        let name = model.trim_start_matches("models/").to_ascii_lowercase();
        use api::ReasoningEffort as Effort;
        let gemini3 = name.contains("gemini-3");
        if p.reasoning_effort == Some(Effort::None) {
            sampling["thinkingConfig"] = if gemini3 {
                json!({"thinkingLevel":"minimal","includeThoughts":false})
            } else {
                json!({"thinkingBudget":0,"includeThoughts":false})
            };
        } else if gemini3 {
            let level = p.reasoning_effort.or_else(|| {
                p.thinking_budget.map(|b| match b {
                    0..=1024 => Effort::Low,
                    1025..=8192 => Effort::Medium,
                    _ => Effort::High,
                })
            });
            if let Some(level) = level {
                let level = match level {
                    Effort::Xhigh => Effort::High,
                    Effort::Medium if name.contains("gemini-3-pro") => Effort::High,
                    other => other,
                };
                sampling["thinkingConfig"] = json!({"thinkingLevel":level,"includeThoughts":true});
            }
        } else {
            // Gemini 2.5 uses token budgets. An explicit budget takes precedence.
            let budget = p.thinking_budget.or_else(|| {
                if !name.contains("gemini-2.5") {
                    return None;
                }
                p.reasoning_effort.map(|effort| match effort {
                    Effort::None => 0,
                    Effort::Low => 1024,
                    Effort::Medium => 8192,
                    Effort::High => 16384,
                    Effort::Xhigh => 24576,
                })
            });
            if let Some(b) = budget {
                let b = if name.contains("gemini-2.5-pro") {
                    b.max(128)
                } else {
                    b
                };
                sampling["thinkingConfig"] = json!({"thinkingBudget":b,"includeThoughts":b>0});
            }
        }
    }
    if kind == OpenAiCompat {
        if responses {
            if let Some(effort) = p.reasoning_effort {
                if effort == api::ReasoningEffort::None {
                    sampling["reasoning"] = json!({"effort": "none"});
                } else {
                    sampling["reasoning"] = json!({"effort": effort, "summary": "auto"});
                    sampling["include"] = json!(["reasoning.encrypted_content"]);
                }
            } else if developer_role(model) {
                sampling["include"] = json!(["reasoning.encrypted_content"]);
            }
        } else if let Some(effort) = p.reasoning_effort {
            sampling["reasoning_effort"] = json!(effort);
        }
    }
}

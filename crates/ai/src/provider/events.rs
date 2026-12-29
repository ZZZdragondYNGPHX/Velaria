use super::*;
use std::collections::{BTreeMap, BTreeSet};

/// Input and output totals include their cache and thinking subsets respectively.
#[derive(Debug, Default, Clone, Copy, PartialEq, Eq, serde::Serialize)]
pub struct TokenUsage {
    pub input_tokens: u64,
    pub cached_tokens: u64,
    pub cache_write_tokens: u64,
    pub output_tokens: u64,
    pub thinking_tokens: u64,
}

fn string(v: &Value) -> &str {
    v.as_str().unwrap_or_default()
}

impl TokenUsage {
    fn update(&mut self, kind: ProviderKind, u: &Value) {
        if !u.is_object() {
            return;
        }
        let count = |key: &str, previous: u64| u[key].as_u64().unwrap_or(previous);
        match kind {
            Anthropic => {
                // message_start has input counts, message_delta has cumulative output.
                let fresh = self
                    .input_tokens
                    .saturating_sub(self.cached_tokens)
                    .saturating_sub(self.cache_write_tokens);
                self.cached_tokens = count("cache_read_input_tokens", self.cached_tokens);
                self.cache_write_tokens =
                    count("cache_creation_input_tokens", self.cache_write_tokens);
                self.input_tokens = count("input_tokens", fresh)
                    .saturating_add(self.cached_tokens)
                    .saturating_add(self.cache_write_tokens);
                self.output_tokens = count("output_tokens", self.output_tokens);
            }
            Gemini => {
                self.input_tokens = count("promptTokenCount", self.input_tokens);
                self.cached_tokens = count("cachedContentTokenCount", self.cached_tokens);
                let visible = self.output_tokens.saturating_sub(self.thinking_tokens);
                self.thinking_tokens = count("thoughtsTokenCount", self.thinking_tokens);
                self.output_tokens =
                    count("candidatesTokenCount", visible).saturating_add(self.thinking_tokens);
            }
            OpenAiCompat => {
                self.input_tokens =
                    count("input_tokens", count("prompt_tokens", self.input_tokens));
                self.cached_tokens = u["input_tokens_details"]["cached_tokens"]
                    .as_u64()
                    .or_else(|| u["prompt_tokens_details"]["cached_tokens"].as_u64())
                    .unwrap_or_else(|| count("prompt_cache_hit_tokens", self.cached_tokens));
                self.cache_write_tokens =
                    count("cache_creation_input_tokens", self.cache_write_tokens);
                self.output_tokens = count(
                    "output_tokens",
                    count("completion_tokens", self.output_tokens),
                );
                self.thinking_tokens = u["output_tokens_details"]["reasoning_tokens"]
                    .as_u64()
                    .or_else(|| u["completion_tokens_details"]["reasoning_tokens"].as_u64())
                    .unwrap_or(self.thinking_tokens);
            }
            Ollama => {
                self.input_tokens = count("prompt_eval_count", self.input_tokens);
                self.output_tokens = count("eval_count", self.output_tokens);
            }
        }
    }
}

#[derive(Default)]
pub(super) struct Events {
    pub usage: TokenUsage,
    pub finish_reason: Option<FinishReason>,
    pub calls: BTreeMap<u64, ToolCall>,
    pub blocks: BTreeMap<u64, Value>,
    pub has_output: bool,
    pub complete: bool,
    pub reasoning_content: String,
    streamed_items: BTreeSet<u64>,
    pub(super) tool_bytes: usize,
}

impl Events {
    pub fn push(
        &mut self,
        kind: ProviderKind,
        responses: bool,
        v: &Value,
        log: &LogContext,
    ) -> Result<ChatDelta> {
        let event = string(&v["type"]);
        if !v["error"].is_null()
            || matches!(event, "error" | "response.failed")
            || v["status"] == "failed"
        {
            let text = v.to_string();
            let quota = quota_error(&text);
            log.error(text);
            return Err(if quota {
                quota_exceeded()
            } else {
                protocol_error("Provider stream error")
            });
        }
        let mut part = ChatDelta::default();
        let reason = match kind {
            OpenAiCompat if responses => self.responses(v, &mut part),
            OpenAiCompat | Ollama => {
                let choice = &v["choices"][0];
                let d = if kind == Ollama {
                    v.get("message")
                } else {
                    choice.get("delta").or_else(|| choice.get("message"))
                };
                if let Some(d) = d {
                    part.content = string(&d["content"]).into();
                    let thinking = d["reasoning_content"]
                        .as_str()
                        .or_else(|| d["thinking"].as_str());
                    if let Some(value) = thinking {
                        self.reasoning_content.push_str(value);
                    }
                    part.thinking = thinking.unwrap_or_else(|| string(&d["reasoning"])).into();
                    for (i, item) in d["tool_calls"].as_array().into_iter().flatten().enumerate() {
                        let f = &item["function"];
                        let index = item["index"]
                            .as_u64()
                            .or_else(|| f["index"].as_u64())
                            .unwrap_or(if kind == Ollama {
                                self.calls.len() as u64
                            } else {
                                i as u64
                            });
                        let call = self.calls.entry(index).or_default();
                        let id = string(&item["id"]);
                        let name = string(&f["name"]);
                        if call.id != id {
                            self.tool_bytes += id.len();
                            call.id.push_str(id);
                        }
                        call.name.push_str(name);
                        self.tool_bytes += name.len();
                        match &f["arguments"] {
                            Value::String(s) => {
                                call.arguments_raw.push_str(s);
                                self.tool_bytes += s.len();
                            }
                            value if value.is_object() => {
                                call.arguments_raw = value.to_string();
                                self.tool_bytes += call.arguments_raw.len();
                            }
                            _ => (),
                        }
                    }
                }
                if kind == Ollama {
                    self.usage.update(kind, v);
                    if v["done"] == true {
                        finish_reason(kind, &v["done_reason"], log)
                    } else {
                        None
                    }
                } else {
                    self.usage.update(kind, &v["usage"]);
                    finish_reason(kind, &choice["finish_reason"], log)
                }
            }
            Anthropic => {
                self.usage.update(kind, &v["message"]["usage"]);
                self.usage.update(kind, &v["usage"]);
                let index = v["index"].as_u64().unwrap_or(0);
                match event {
                    "content_block_start" => {
                        self.anthropic_block(index, &v["content_block"], &mut part)
                    }
                    "content_block_delta" => {
                        let d = &v["delta"];
                        part.content = string(&d["text"]).into();
                        part.thinking = string(&d["thinking"]).into();
                        if let Some(raw) = d["partial_json"].as_str() {
                            self.calls
                                .get_mut(&index)
                                .ok_or_else(|| protocol_error("Missing tool_use"))?
                                .arguments_raw
                                .push_str(raw);
                            self.tool_bytes += raw.len();
                        }
                        if let Some(block) = self.blocks.get_mut(&index) {
                            for key in ["thinking", "signature"] {
                                if let Some(s) = d[key].as_str() {
                                    if !block[key].is_string() {
                                        block[key] = "".into();
                                    }
                                    if let Value::String(value) = &mut block[key] {
                                        value.push_str(s);
                                    }
                                }
                            }
                        }
                    }
                    "message_stop" => self.complete = true,
                    _ => {
                        for (i, block) in v["content"].as_array().into_iter().flatten().enumerate()
                        {
                            self.anthropic_block(i as u64, block, &mut part);
                        }
                    }
                }
                let stop = v.get("stop_reason").unwrap_or(&v["delta"]["stop_reason"]);
                finish_reason(kind, stop, log)
            }
            Gemini => {
                self.usage.update(kind, &v["usageMetadata"]);
                let candidate = &v["candidates"][0];
                for item in candidate["content"]["parts"]
                    .as_array()
                    .into_iter()
                    .flatten()
                {
                    let signature = item["thoughtSignature"]
                        .as_str()
                        .or_else(|| item["thought_signature"].as_str());
                    if let Some(f) = item
                        .get("functionCall")
                        .or_else(|| item.get("function_call"))
                    {
                        let call = ToolCall {
                            id: string(&f["id"]).into(),
                            name: string(&f["name"]).into(),
                            arguments_raw: f
                                .get("args")
                                .map_or_else(|| "{}".into(), Value::to_string),
                            thought_signature: signature.map(str::to_owned),
                        };
                        self.tool_bytes += item.to_string().len();
                        self.calls.insert(self.calls.len() as u64, call);
                    } else {
                        let text = string(&item["text"]);
                        if item["thought"] == true {
                            part.thinking.push_str(text)
                        } else {
                            part.content.push_str(text)
                        }
                        if let Some(signature) = signature {
                            let mut block = item.clone();
                            block.as_object_mut().unwrap().remove("thought_signature");
                            block["thoughtSignature"] = signature.into();
                            self.blocks.insert(self.blocks.len() as u64, block);
                        }
                    }
                }
                if candidate.is_null() && !string(&v["promptFeedback"]["blockReason"]).is_empty() {
                    Some(FinishReason::ContentFilter)
                } else {
                    finish_reason(kind, &candidate["finishReason"], log)
                }
            }
        };
        if self.tool_bytes > MAX_FRAME {
            return Err(protocol_error("Tool calls exceed budget"));
        }
        self.has_output |= !part.content.is_empty() || !part.thinking.is_empty();
        self.finish_reason = reason.or(self.finish_reason);
        self.complete |= self.finish_reason.is_some();
        Ok(part)
    }

    fn anthropic_block(&mut self, index: u64, block: &Value, part: &mut ChatDelta) {
        match string(&block["type"]) {
            "tool_use" => {
                let mut call = ToolCall {
                    id: string(&block["id"]).into(),
                    name: string(&block["name"]).into(),
                    ..Default::default()
                };
                // An empty start object precedes partial_json fragments.
                if block["input"]
                    .as_object()
                    .is_some_and(|map| !map.is_empty())
                {
                    call.arguments_raw = block["input"].to_string();
                }
                self.tool_bytes += block.to_string().len();
                self.calls.insert(index, call);
            }
            "thinking" | "redacted_thinking" => {
                part.thinking.push_str(string(&block["thinking"]));
                self.blocks.insert(index, block.clone());
            }
            "text" => part.content.push_str(string(&block["text"])),
            _ => (),
        }
    }

    fn responses(&mut self, v: &Value, part: &mut ChatDelta) -> Option<FinishReason> {
        let index = v["output_index"].as_u64().unwrap_or(0);
        match string(&v["type"]) {
            "response.output_text.delta" | "response.reasoning_summary_text.delta" => {
                self.streamed_items.insert(index);
                let text = string(&v["delta"]);
                if v["type"] == "response.output_text.delta" {
                    part.content.push_str(text)
                } else {
                    part.thinking.push_str(text)
                }
            }
            "response.function_call_arguments.delta" => {
                let raw = string(&v["delta"]);
                self.calls
                    .entry(index)
                    .or_default()
                    .arguments_raw
                    .push_str(raw);
                self.tool_bytes += raw.len();
            }
            "response.function_call_arguments.done" => {
                if let Some(args) = v["arguments"].as_str() {
                    let call = self.calls.entry(index).or_default();
                    self.tool_bytes += args.len().saturating_sub(call.arguments_raw.len());
                    call.arguments_raw = args.into();
                }
            }
            "response.output_item.added" | "response.output_item.done" => {
                self.response_item(
                    index,
                    &v["item"],
                    v["type"] == "response.output_item.done",
                    part,
                );
            }
            "response.completed" | "response.incomplete" | "" => {
                let response = v.get("response").unwrap_or(v);
                self.usage.update(OpenAiCompat, &response["usage"]);
                for (i, item) in response["output"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .enumerate()
                {
                    self.response_item(i as u64, item, true, part);
                }
                return match string(&response["status"]) {
                    "incomplete"
                        if response["incomplete_details"]["reason"] == "content_filter" =>
                    {
                        Some(FinishReason::ContentFilter)
                    }
                    "incomplete" => Some(FinishReason::Length),
                    _ if v["type"] == "response.incomplete" => Some(FinishReason::Length),
                    _ if response["status"] == "completed" || v["type"] == "response.completed" => {
                        Some(FinishReason::Stop)
                    }
                    _ => None,
                };
            }
            _ => (),
        }
        None
    }

    fn response_item(&mut self, index: u64, item: &Value, done: bool, part: &mut ChatDelta) {
        match string(&item["type"]) {
            "function_call" => {
                let call = self.calls.entry(index).or_default();
                let before = call.id.len() + call.name.len() + call.arguments_raw.len();
                if let Some(id) = item["call_id"].as_str() {
                    call.id = id.into();
                }
                if let Some(name) = item["name"].as_str() {
                    call.name = name.into();
                }
                if let Some(args) = item["arguments"].as_str().filter(|s| !s.is_empty()) {
                    call.arguments_raw = args.into();
                }
                self.tool_bytes += (call.id.len() + call.name.len() + call.arguments_raw.len())
                    .saturating_sub(before);
            }
            "message" | "reasoning" if done => {
                let (blocks, output) = if item["type"] == "reasoning" {
                    if item["encrypted_content"]
                        .as_str()
                        .is_some_and(|s| !s.is_empty())
                    {
                        self.blocks.insert(index, item.clone());
                    }
                    (&item["summary"], &mut part.thinking)
                } else {
                    (&item["content"], &mut part.content)
                };
                if self.streamed_items.insert(index) {
                    for block in blocks.as_array().into_iter().flatten() {
                        output.push_str(string(&block["text"]));
                    }
                }
            }
            _ => (),
        }
    }
}

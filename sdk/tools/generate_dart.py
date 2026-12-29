"""Generate the public Dart values from api-v1.json. No duplicated DTO definitions."""
from __future__ import annotations

import argparse
import json
import re
import subprocess
from pathlib import Path


def pascal(value: str) -> str:
    return "".join(part[:1].upper() + part[1:] for part in re.split(r"[._\-]", value))


def enum_member(value: str) -> str:
    name = pascal(value)
    return "enumValue" if value == "enum" else name[:1].lower() + name[1:]


def dart_name(value: str) -> str:
    return "ApiError" if value == "Error" else value


class Generator:
    def __init__(self, schema: dict):
        self.definitions = schema["$defs"]

    def nonnull(self, schema: dict) -> tuple[dict, bool]:
        if "anyOf" in schema:
            choices = [part for part in schema["anyOf"] if part.get("type") != "null"]
            if len(choices) != 1:
                raise ValueError(f"Unsupported union {schema}")
            return choices[0], len(choices) != len(schema["anyOf"])
        if isinstance(schema.get("type"), list):
            kinds = [kind for kind in schema["type"] if kind != "null"]
            if len(kinds) != 1:
                raise ValueError(f"Unsupported types {schema}")
            return dict(schema, type=kinds[0]), "null" in schema["type"]
        return schema, False

    def type(self, schema: dict | bool, optional: bool = False) -> str:
        if schema is True or not schema or not (schema.keys() & {"type", "$ref", "anyOf"}):
            return "Object?"
        schema, nullable = self.nonnull(schema)
        if "$ref" in schema:
            name = schema["$ref"].split("/")[-1]
            definition = self.definitions[name]
            kind = dart_name(name) if "properties" in definition or "oneOf" in definition or "enum" in definition else self.type(definition)
        else:
            kind = schema.get("type")
            if kind in ("string", "boolean", "integer", "number"):
                kind = {"string": "String", "boolean": "bool", "integer": "int", "number": "num"}[kind]
            elif kind == "array":
                kind = f"List<{self.type(schema['items'])}>"
            elif kind == "object":
                kind = f"Map<String, {self.type(schema.get('additionalProperties', True))}>"
            elif kind == "null":
                kind = "Object?"
            else:
                raise ValueError(f"Unsupported type {schema}")
        return kind if not (nullable or optional) or kind.endswith("?") else kind + "?"

    def read(self, schema: dict | bool, value: str, optional: bool = False) -> str:
        if schema is True or not schema or not (schema.keys() & {"type", "$ref", "anyOf"}):
            return value
        schema, nullable = self.nonnull(schema)
        if nullable or optional:
            kind = self.type(schema, True)
            if kind in {"String?", "int?", "num?", "bool?"}:
                return f"{value} as {kind}"
            return f"{value} == null ? null : {self.read(schema, value)}"
        if "$ref" in schema:
            name = schema["$ref"].split("/")[-1]
            definition = self.definitions[name]
            if "enum" in definition:
                return f"{dart_name(name)}.fromJson({value} as String)"
            if "properties" in definition or "oneOf" in definition:
                return f"{dart_name(name)}.fromJson(_jsonObject({value}))"
            return self.read(definition, value)
        if schema.get("type") == "array":
            item = self.read(schema["items"], "item")
            return f"({value} as List).map((item) => {item}).toList(growable: false)"
        if schema.get("type") == "object":
            item = self.read(schema.get("additionalProperties", True), "item")
            return f"({value} as Map).map((key, item) => MapEntry(key as String, {item}))"
        return f"{value} as {self.type(schema)}"

    def literal(self, value: object) -> str:
        if value == []:
            return "const []"
        if value == {}:
            return "const {}"
        return json.dumps(value, ensure_ascii=False).replace("$", r"\$")

    def constant(self, schema: dict, value: object) -> str:
        if value is None:
            return "null"
        if "$ref" in schema:
            name = schema["$ref"].split("/")[-1]
            definition = self.definitions[name]
            if "enum" in definition:
                return f"{dart_name(name)}.{enum_member(value)}"
            if "oneOf" in definition:
                case = next(part for part in definition["oneOf"] if part["properties"]["type"]["const"] == value["type"])
                fields = case["properties"]
                arguments = ", ".join(
                    f"{key}: {self.constant(fields[key], item)}"
                    for key, item in value.items() if "const" not in fields[key]
                )
                return f"const {dart_name(name)}{pascal(value['type'])}({arguments})"
            if "properties" in definition:
                fields = definition["properties"]
                arguments = ", ".join(
                    f"{key}: {self.constant(fields[key], item)}"
                    for key, item in value.items()
                )
                return f"const {dart_name(name)}({arguments})"
            return self.constant(definition, value)
        if isinstance(value, list):
            return "const [" + ", ".join(self.constant(schema.get("items", {}), item) for item in value) + "]"
        if isinstance(value, dict):
            item_schema = schema.get("additionalProperties", {})
            if item_schema is True:
                item_schema = {}
            return "const {" + ", ".join(f"{self.literal(key)}: {self.constant(item_schema, item)}" for key, item in value.items()) + "}"
        return self.literal(value)

    def object(self, name: str, definition: dict, parent: str | None = None) -> list[str]:
        definition = dict(definition, properties={key: {} if value is True else value for key, value in definition["properties"].items()})
        fields = {key: value for key, value in definition["properties"].items() if "const" not in value}
        required = definition.get("required", [])
        optional = {key: key not in required and "default" not in spec for key, spec in fields.items()}
        lines = [f"final class {name}" + (f" extends {parent}" if parent else "") + " {"]
        for key, spec in fields.items():
            lines.append(f"  final {self.type(spec, optional[key])} {key};")
        parameters = []
        for key, spec in fields.items():
            if spec.get("default") is not None:
                parameters.append(f"this.{key} = {self.constant(spec, spec['default'])}")
            else:
                parameters.append(("required " if key in required else "") + f"this.{key}")
        args = "{" + ", ".join(parameters) + "}" if parameters else ""
        lines.append(f"  const {name}({args});")
        lines.append(f"  factory {name}.fromJson(Map<String, Object?> json) => {name}(")
        for key, spec in fields.items():
            value = f"json['{key}']"
            expression = self.read(spec, value, optional[key])
            if spec.get("default") is not None:
                expression = f"{value} == null ? {self.constant(spec, spec['default'])} : {expression}"
            lines.append(f"    {key}: {expression},")
        lines.extend(["  );", "  Map<String, Object?> toJson() => {"])
        for key, spec in definition["properties"].items():
            expression = self.literal(spec["const"]) if "const" in spec else f"_encode({key})"
            # Optional, non-nullable fields must be absent rather than JSON null.
            # This includes source-scoped commands without a stage identity.
            omit_null = optional.get(key, False) and not self.type(spec).endswith("?")
            prefix = f"if ({key} != null) " if omit_null else ""
            lines.append(f"    {prefix}'{key}': {expression},")
        lines.extend(["  };", "}", ""])
        return lines

    def generate(self) -> str:
        lines = ["// GENERATED from crates/api. Run sdk/tools/generate_dart.py after exporting the schema.", "// ignore_for_file: unnecessary_cast", ""]
        for source_name, definition in self.definitions.items():
            name = dart_name(source_name)
            if "enum" in definition:
                members = [(enum_member(value), value) for value in definition["enum"]]
                lines.extend([f"enum {name} {{", ",\n".join(f"  {field}('{value}')" for field, value in members) + ";", f"  const {name}(this.value);", "  final String value;", "  String toJson() => value;", f"  static {name} fromJson(String value) => values.firstWhere(", "    (item) => item.value == value,", f"    orElse: () => throw FormatException('Unknown {name}: $value'),", "  );", "}", ""])
            elif "oneOf" in definition:
                lines.extend([f"sealed class {name} {{", f"  const {name}();", "  Map<String, Object?> toJson();", f"  factory {name}.fromJson(Map<String, Object?> json) => switch (json['type']) {{"])
                for case in definition["oneOf"]:
                    tag = case["properties"]["type"]["const"]
                    lines.append(f"    '{tag}' => {name}{pascal(tag)}.fromJson(json),")
                lines.extend([f"    _ => throw FormatException('Unknown {name} type'),", "  };", "}", ""])
                for case in definition["oneOf"]:
                    tag = case["properties"]["type"]["const"]
                    lines.extend(self.object(name + pascal(tag), case, name))
            elif "properties" in definition:
                lines.extend(self.object(name, definition))
        lines.extend([
            "// JSON object factories only read this wrapper. JSON decoding already",
            "// produces typed string-keyed maps; retain validation for raw callers.",
            "Map<String, Object?> _jsonObject(Object? value) =>",
            "    value is Map<String, Object?> ? value : Map<String, Object?>.from(value as Map);",
            "",
        ])
        lines.extend(["Object? _encode(Object? value) {", "  if (value == null || value is String || value is num || value is bool) return value;", "  if (value is List) return value.map(_encode).toList(growable: false);", "  if (value is Map) return value.map((key, item) => MapEntry(key as String, _encode(item)));", "  return (value as dynamic).toJson();", "}", ""])
        return "\n".join(lines)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    schema = json.loads((root / "schema/api-v1.json").read_text(encoding="utf-8"))
    output = root / "dart/lib/src/models.dart"
    formatted = subprocess.run(
        ["dart", "format", "--output=show"],
        input=Generator(schema).generate(),
        text=True,
        encoding="utf-8",
        capture_output=True,
        check=True,
    )
    source = formatted.stdout
    if args.check:
        if output.read_text(encoding="utf-8") != source:
            raise SystemExit("Dart DTOs need regeneration")
    else:
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(source, encoding="utf-8", newline="\n")

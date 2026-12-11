; Definitions and calls of Rust. Capture convention: see README.md.

; Leading lines: doc comments, comments and attributes above a definition.
[(line_comment) (block_comment) (attribute_item)] @leading

; Functions. Functions directly inside an impl or trait become methods.
(function_item name: (identifier) @definition.name) @definition.function
(function_signature_item name: (identifier) @definition.name) @definition.function

; Types.
(struct_item name: (type_identifier) @definition.name) @definition.type
(enum_item name: (type_identifier) @definition.name) @definition.type
(union_item name: (type_identifier) @definition.name) @definition.type
(trait_item name: (type_identifier) @definition.name) @definition.interface

; `impl Foo` and `impl Trait for Foo`: named after the type, qualified by the
; trait.
(impl_item
  trait: (_)? @definition.qualifier
  type: (_) @definition.name.type) @definition.impl

(mod_item name: (identifier) @definition.name) @definition.module
(macro_definition name: (identifier) @definition.name) @definition.macro

(const_item name: (identifier) @definition.name) @definition.constant
(static_item name: (identifier) @definition.name) @definition.constant
(type_item name: (type_identifier) @definition.name) @definition.type_alias
(field_declaration name: (field_identifier) @definition.name) @definition.field

; Calls: `f()`, `a::b::f()`, `x.f()`, each optionally with a turbofish. A
; receiver reached through `::` names a module or type (`@call.receiver.path`).
(call_expression function: (identifier) @call.name)
(call_expression
  function: (scoped_identifier path: (_) @call.receiver.path name: (identifier) @call.name))
(call_expression
  function: (field_expression value: (_) @call.receiver field: (field_identifier) @call.name))
(call_expression
  function: (generic_function function: (identifier) @call.name))
(call_expression
  function: (generic_function
    function: (scoped_identifier path: (_) @call.receiver.path name: (identifier) @call.name)))
(call_expression
  function: (generic_function
    function: (field_expression value: (_) @call.receiver field: (field_identifier) @call.name)))

; Macro invocations are calls named after the macro.
(macro_invocation macro: (identifier) @call.name)
(macro_invocation
  macro: (scoped_identifier path: (_) @call.receiver.path name: (identifier) @call.name))

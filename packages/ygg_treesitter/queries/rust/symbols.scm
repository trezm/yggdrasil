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

; Macro invocations are calls named after the macro, flagged as macros.
(macro_invocation macro: (identifier) @call.name) @call.macro
(macro_invocation
  macro: (scoped_identifier path: (_) @call.receiver.path name: (identifier) @call.name)) @call.macro

; Calls inside macro arguments, which tree-sitter leaves as token trees:
; `f(…)`, `x.f(…)` and `A::f(…)` in the arguments (receivers and paths of one
; segment), up to three token-tree levels deep. `default` is a keyword token
; there. `@call.arguments` must directly follow the name and open with `(`;
; a name after `fn` is a definition, not a call. The tokens of template macros
; (`quote!` and friends) are generated code, not calls of the enclosing
; function. Macro definitions are not invocations, so `macro_rules!` bodies
; stay out.
((macro_invocation
  macro: (_) @_macro
  (token_tree [(identifier) "default"] @call.name . (token_tree) @call.arguments))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree (token_tree [(identifier) "default"] @call.name . (token_tree) @call.arguments)))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree (token_tree (token_tree [(identifier) "default"] @call.name . (token_tree) @call.arguments))))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree
    [(identifier) (self)] @call.receiver . "." . [(identifier) "default"] @call.name . (token_tree) @call.arguments))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree (token_tree
    [(identifier) (self)] @call.receiver . "." . [(identifier) "default"] @call.name . (token_tree) @call.arguments)))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree (token_tree (token_tree
    [(identifier) (self)] @call.receiver . "." . [(identifier) "default"] @call.name . (token_tree) @call.arguments))))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree
    [(identifier) (self) (super) (crate)] @call.receiver.path . "::" . [(identifier) "default"] @call.name . (token_tree) @call.arguments))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree (token_tree
    [(identifier) (self) (super) (crate)] @call.receiver.path . "::" . [(identifier) "default"] @call.name . (token_tree) @call.arguments)))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))
((macro_invocation
  macro: (_) @_macro
  (token_tree (token_tree (token_tree
    [(identifier) (self) (super) (crate)] @call.receiver.path . "::" . [(identifier) "default"] @call.name . (token_tree) @call.arguments))))
  (#not-match? @_macro "(^|::)(quote|quote_spanned|parse_quote|parse_quote_spanned)$"))

; Supertraits: `trait A: B + fmt::Debug`.
(trait_item
  name: (_) @definition.name
  bounds: (trait_bounds
    [(type_identifier) (scoped_type_identifier) (generic_type)] @definition.supertype))

; Bindings: parameters, closure parameters, `let`, loop and pattern
; variables, statics and consts.
(parameter pattern: (identifier) @binding.name type: (_) @binding.type)
(closure_parameters (identifier) @binding.name)
(let_declaration pattern: (identifier) @binding.name)
(let_declaration pattern: (identifier) @binding.name type: (_) @binding.type)
(for_expression pattern: (identifier) @binding.name)
(tuple_pattern (identifier) @binding.name)
(tuple_struct_pattern type: (_) (identifier) @binding.name)
(field_pattern name: (shorthand_field_identifier) @binding.name)
(field_pattern pattern: (identifier) @binding.name)
(static_item name: (identifier) @binding.name type: (_) @binding.type)
(const_item name: (identifier) @binding.name type: (_) @binding.type)

; Types evident from an initialiser without a declared type: `Foo { .. }`,
; `Foo::new(..)`, `Foo::default()`, `Foo::with_*`, `Foo::from*`,
; `Foo::new_*` (through a turbofish too), but not inside a method chain.
(let_declaration
  pattern: (identifier) @binding.name
  !type
  value: (struct_expression name: (_) @binding.type))
(let_declaration
  pattern: (identifier) @binding.name
  !type
  value: (call_expression
    function: [
      (scoped_identifier path: (_) @binding.type name: (identifier) @_constructor)
      (generic_function
        function: (scoped_identifier path: (_) @binding.type name: (identifier) @_constructor))])
  (#match? @binding.type "^([a-z_][a-z0-9_]*::)*[A-Z]")
  (#match? @_constructor "^(new|default|with_.*|from.*|new_.*)$"))

; Type parameters, with the item that declares them.
(_
  type_parameters: (type_parameters
    (type_parameter name: (_) @type_parameter.name))) @type_parameter.owner

; Imports: `use` trees (read in Dart, see README.md) and `extern crate`.
(use_declaration argument: (_) @import.tree)
(extern_crate_declaration name: (identifier) @import.tree !alias)
(extern_crate_declaration name: (identifier) @import.tree alias: (identifier) @import.tree)

; Definitions and calls of Dart. Capture convention: see README.md.
;
; The grammar represents a function as a signature node followed by a SIBLING
; function_body, and a call as a flat run of siblings: a primary expression,
; then selectors, the last of which holds the argument list.

; Leading lines: comments, doc comments and annotations above a definition.
[(comment) (documentation_comment) (annotation)] @leading

; Functions, getters, setters and operators. Signatures directly inside a
; class, mixin, enum or extension become methods.
(function_signature name: (identifier) @definition.name) @definition.function
(getter_signature name: (identifier) @definition.name) @definition.function
(setter_signature name: (identifier) @definition.name) @definition.function
(operator_signature (binary_operator) @definition.name) @definition.function

; Constructors are named after their last identifier: `Foo` for `Foo()`,
; `named` for `Foo.named()`.
(constructor_signature name: (identifier) @definition.name . (formal_parameter_list)) @definition.constructor
(constant_constructor_signature name: (identifier) @definition.name . (formal_parameter_list)) @definition.constructor
(factory_constructor_signature (identifier) @definition.name . (formal_parameter_list)) @definition.constructor
(redirecting_factory_constructor_signature (identifier) @definition.name . (formal_parameter_list)) @definition.constructor

; The body is the sibling after the signature.
((function_signature name: (identifier) @definition.name) . (function_body) @definition.extent)
((getter_signature name: (identifier) @definition.name) . (function_body) @definition.extent)
((setter_signature name: (identifier) @definition.name) . (function_body) @definition.extent)
((method_signature (_ name: (identifier) @definition.name)) @definition.extent . (function_body) @definition.extent)
((method_signature (operator_signature (binary_operator) @definition.name)) @definition.extent . (function_body) @definition.extent)
((method_signature (factory_constructor_signature (identifier) @definition.name . (formal_parameter_list))) @definition.extent . (function_body) @definition.extent)
; Bodiless members (abstract methods, constructors with initializers or
; redirections) are wrapped in a declaration.
(declaration (_ name: (identifier) @definition.name)) @definition.extent
(declaration (redirecting_factory_constructor_signature (identifier) @definition.name . (formal_parameter_list))) @definition.extent
; Local functions.
(local_function_declaration (lambda_expression parameters: (function_signature name: (identifier) @definition.name))) @definition.extent
; Closures bound to a name: `final f = (x) => x;`.
(initialized_variable_definition name: (identifier) @definition.name value: (function_expression)) @definition.function

(class_definition name: (identifier) @definition.name) @definition.type
(class_definition (interface) name: (identifier) @definition.name) @definition.interface
(mixin_declaration (mixin) . (identifier) @definition.name) @definition.type
(enum_declaration name: (identifier) @definition.name) @definition.type
(extension_type_declaration name: (identifier) @definition.name) @definition.type
; `extension E on Foo` attaches members to Foo; the extension name qualifies.
(extension_declaration
  name: (identifier)? @definition.qualifier
  class: (type_identifier) @definition.name.type) @definition.impl
(type_alias . (type_identifier) @definition.name "=") @definition.type_alias
(type_alias (type_identifier) @definition.name . (formal_parameter_list)) @definition.type_alias

; Fields and top-level constants and variables.
(class_body
  (declaration
    [(initialized_identifier_list (initialized_identifier . (identifier) @definition.name))
     (static_final_declaration_list (static_final_declaration . (identifier) @definition.name))]) @definition.field)
(program (static_final_declaration_list (static_final_declaration . (identifier) @definition.name) @definition.constant))
(program (initialized_identifier_list (initialized_identifier . (identifier) @definition.name) @definition.variable))

; Calls. `f()`: an identifier directly followed by an argument selector.
((identifier) @call.name . (selector (argument_part)))
; `a.b.f()`: the receiver is everything from the primary expression to the
; selector before the name.
([(identifier) (this) (parenthesized_expression) (string_literal) (list_literal)
   (set_or_map_literal) (new_expression) (const_object_expression)] @call.receiver
  .
  (selector)* @call.receiver
  .
  (selector [(unconditional_assignable_selector (identifier) @call.name)
             (conditional_assignable_selector (identifier) @call.name)])
  .
  (selector (argument_part)))
; `super.f()`.
((super) @call.receiver
  .
  (unconditional_assignable_selector (identifier) @call.name)
  .
  (selector (argument_part)))
; Cascades: `x..f()`.
([(identifier) (this) (parenthesized_expression)] @call.receiver
  .
  (selector)* @call.receiver
  (cascade_section (cascade_selector (identifier) @call.name) . (argument_part)))
; `new Foo()`, `const Foo.named()`.
(new_expression (type_identifier) @call.name . (arguments))
(new_expression (type_identifier) @call.receiver . (identifier) @call.name . (arguments))
(const_object_expression (type_identifier) @call.name . (arguments))
(const_object_expression (type_identifier) @call.receiver . (identifier) @call.name . (arguments))

; Supertypes: `extends`, `with`, `implements`, and a mixin's `on`.
(class_definition
  name: (identifier) @definition.name
  superclass: (superclass (type_identifier) @definition.supertype))
(class_definition
  name: (identifier) @definition.name
  superclass: (superclass (mixins (type_identifier) @definition.supertype)))
(class_definition
  name: (identifier) @definition.name
  interfaces: (interfaces (type_identifier) @definition.supertype))
(mixin_declaration (mixin) . (identifier) @definition.name (type_identifier) @definition.supertype)
(mixin_declaration (mixin) . (identifier) @definition.name (interfaces (type_identifier) @definition.supertype))

; Bindings. A declared type is a type identifier, optionally followed by
; type arguments, directly before the name.
(formal_parameter name: (identifier) @binding.name)
; Untyped closure parameters carry no `name` field.
(formal_parameter . (identifier) @binding.name .)
(formal_parameter (type_identifier) @binding.type . name: (identifier) @binding.name)
(formal_parameter (type_identifier) @binding.type . (nullable_type) . name: (identifier) @binding.name)
(formal_parameter
  (type_identifier) @binding.type . (type_arguments) @binding.type . name: (identifier) @binding.name)
(formal_parameter
  (type_identifier) @binding.type . (type_arguments) @binding.type . (nullable_type) . name: (identifier) @binding.name)
(initialized_variable_definition name: (identifier) @binding.name)
(initialized_variable_definition (type_identifier) @binding.type . name: (identifier) @binding.name)
(initialized_variable_definition (type_identifier) @binding.type . (nullable_type) . name: (identifier) @binding.name)
(initialized_variable_definition
  (type_identifier) @binding.type . (type_arguments) @binding.type . name: (identifier) @binding.name)
(initialized_variable_definition
  (type_identifier) @binding.type . (type_arguments) @binding.type . (nullable_type) . name: (identifier) @binding.name)
; `p.Foo x`: an import prefix is a type identifier of its own, kept as `p.Foo`.
(formal_parameter
  (type_identifier) @binding.type . (type_identifier) @binding.type . name: (identifier) @binding.name)
(formal_parameter
  (type_identifier) @binding.type . (type_identifier) @binding.type . (nullable_type) . name: (identifier) @binding.name)
(formal_parameter
  (type_identifier) @binding.type . (type_identifier) @binding.type . (type_arguments) @binding.type
  . name: (identifier) @binding.name)
(formal_parameter
  (type_identifier) @binding.type . (type_identifier) @binding.type . (type_arguments) @binding.type
  . (nullable_type) . name: (identifier) @binding.name)
(initialized_variable_definition
  (type_identifier) @binding.type . (type_identifier) @binding.type . name: (identifier) @binding.name)
(initialized_variable_definition
  (type_identifier) @binding.type . (type_identifier) @binding.type . (nullable_type) . name: (identifier) @binding.name)
(initialized_variable_definition
  (type_identifier) @binding.type . (type_identifier) @binding.type . (type_arguments) @binding.type
  . name: (identifier) @binding.name)
(initialized_variable_definition
  (type_identifier) @binding.type . (type_identifier) @binding.type . (type_arguments) @binding.type
  . (nullable_type) . name: (identifier) @binding.name)
(for_loop_parts name: (identifier) @binding.name)
(for_loop_parts (type_identifier) @binding.type . name: (identifier) @binding.name)
(catch_parameters (identifier) @binding.name)
(program (static_final_declaration_list (static_final_declaration . (identifier) @binding.name)))
(program (initialized_identifier_list (initialized_identifier . (identifier) @binding.name)))

; Types evident from an untyped initialiser: `Foo(…)`, `Foo.named(…)`,
; `new Foo(…)`, `const Foo(…)`.
((initialized_variable_definition
  . [(final_builtin) (inferred_type) (const_builtin)]
  . name: (identifier) @binding.name
  . value: (identifier) @binding.type
  . value: (selector (argument_part)) .)
  (#match? @binding.type "^_?[A-Z]"))
((initialized_variable_definition
  . [(final_builtin) (inferred_type) (const_builtin)]
  . name: (identifier) @binding.name
  . value: (identifier) @binding.type
  . value: (selector (unconditional_assignable_selector))
  . value: (selector (argument_part)) .)
  (#match? @binding.type "^_?[A-Z]"))
(initialized_variable_definition
  . [(final_builtin) (inferred_type) (const_builtin)]
  . name: (identifier) @binding.name
  . value: [(new_expression . (type_identifier) @binding.type) (const_object_expression . (type_identifier) @binding.type)] .)
((static_final_declaration
  . (identifier) @binding.name
  . (identifier) @binding.type
  . (selector (argument_part)) .)
  (#match? @binding.type "^_?[A-Z]"))
((static_final_declaration
  . (identifier) @binding.name
  . (identifier) @binding.type
  . (selector (unconditional_assignable_selector))
  . (selector (argument_part)) .)
  (#match? @binding.type "^_?[A-Z]"))
(static_final_declaration
  . (identifier) @binding.name
  . [(new_expression . (type_identifier) @binding.type) (const_object_expression . (type_identifier) @binding.type)] .)

; `p.Foo(…)` through an import prefix: the type keeps the prefix (`p.Foo`).
((initialized_variable_definition
  . [(final_builtin) (inferred_type) (const_builtin)]
  . name: (identifier) @binding.name
  . value: (identifier) @binding.type @_prefix
  . value: (selector (unconditional_assignable_selector (identifier) @_class)) @binding.type
  . value: (selector (argument_part)) .)
  (#match? @_prefix "^_?[a-z]")
  (#match? @_class "^_?[A-Z]"))
((static_final_declaration
  . (identifier) @binding.name
  . (identifier) @binding.type @_prefix
  . (selector (unconditional_assignable_selector (identifier) @_class)) @binding.type
  . (selector (argument_part)) .)
  (#match? @_prefix "^_?[a-z]")
  (#match? @_class "^_?[A-Z]"))

; Type parameters, with the declaration that declares them: a function's
; signature and its sibling body together.
(_ type_parameters: (type_parameters (type_parameter . (type_identifier) @type_parameter.name))) @type_parameter.owner
((function_signature (type_parameters (type_parameter . (type_identifier) @type_parameter.name))) @type_parameter.owner
  . (function_body) @type_parameter.owner)
((method_signature
  (function_signature (type_parameters (type_parameter . (type_identifier) @type_parameter.name)))) @type_parameter.owner
  . (function_body) @type_parameter.owner)
(function_signature (type_parameters (type_parameter . (type_identifier) @type_parameter.name))) @type_parameter.owner

; Imports with a prefix (`import 'package:p/x.dart' as x;`); imports without
; one bind no name.
(import_specification
  [(configurable_uri (uri (string_literal) @import.source)) (uri (string_literal) @import.source)]
  (identifier) @import.name)

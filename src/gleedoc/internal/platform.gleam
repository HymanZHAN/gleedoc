/// The platform the current program is running on.
pub opaque type Platform {
  Erlang
  /// `runtime` is one of `"nodejs"`, `"deno"` or `"bun"`.
  JavaScript(runtime: String)
}

/// Detect the platform the current program is running on.
fn current() -> Platform {
  case runtime() {
    "beam" -> Erlang
    runtime -> JavaScript(runtime)
  }
}

/// The `gleam test` flags that select the given platform.
pub fn gleam_flags() -> List(String) {
  let platform = current()
  case platform {
    Erlang -> ["--target", "erlang"]
    JavaScript(runtime) -> ["--target", "javascript", "--runtime", runtime]
  }
}

/// The name of the JavaScript runtime, or `"beam"` when running on Erlang.
@external(javascript, "./platform_ffi.mjs", "runtime")
fn runtime() -> String {
  "beam"
}

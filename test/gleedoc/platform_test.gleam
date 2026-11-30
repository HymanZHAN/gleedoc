import gleam/list
import gleedoc/internal/platform

pub fn gleam_flags_test() {
  case target() {
    "erlang" -> {
      assert platform.gleam_flags() == ["--target", "erlang"]
    }
    "javascript" -> {
      let assert ["--target", "javascript", "--runtime", runtime] =
        platform.gleam_flags()
      assert ["deno", "bun", "nodejs"] |> list.contains(runtime)
    }
    _ -> panic as "unknown target"
  }
}

@target(erlang)
fn target() {
  "erlang"
}

@target(javascript)
fn target() {
  "javascript"
}

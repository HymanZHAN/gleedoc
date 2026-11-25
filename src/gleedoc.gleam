import envoy
import filepath
import gleam/bool
import gleam/io
import gleam/list
import gleam/result
import gleam/string
import gleedoc/internal/extract
import gleedoc/internal/generate.{Config}
import gleedoc/internal/parse
import gleedoc/internal/platform
import shellout.{LetBeStderr, LetBeStdout, SetEnvironment}
import simplifile
import snag

/// Environment variable used to detect whether the current `gleam test`
/// invocation is the initial test-generation pass (set) or the inner
/// invocation that should actually compile and execute the tests (unset).
const test_generation_running = "GLEEDOC_GENERATION_RUNNING"

/// Configuration for a `gleedoc` run.
pub type GleedocConfig {
  GleedocConfig(
    /// A list of imports that will automatically be applied to every generated test file.
    /// Example: `["gleam/int", "gleam/otp/actor"]`
    extra_imports: List(String),
    /// Directory to read source files from, typically `"src"`
    source_dir: String,
    /// Directory to write generated tests to, typically `"test"`
    output_dir: String,
    /// Whether to preserve generated test files in `output_dir` after doc tests finish.
    /// If you are running `gleedoc.run` programmatically, please always set this to `True`.
    preserve_tests: Bool,
    /// Whether to annotate each generated `assert` with `as "file:line"`,
    /// pointing back to the exact source line of the assertion in the doc
    /// comment. When `True` (the default), test failures are reported against
    /// the original source file/line rather than the generated test file.
    source_mapped_errors: Bool,
  )
}

/// Returns a `GleedocConfig` populated with sensible defaults:
/// - `source_dir`: `"src"`
/// - `output_dir`: `"test"`
/// - `extra_imports`: `[]`
/// - `preserve_tests`: `False`
/// - `source_mapped_errors`: `True`
pub fn default() -> GleedocConfig {
  GleedocConfig(
    output_dir: "test",
    source_dir: "src",
    extra_imports: [],
    preserve_tests: False,
    source_mapped_errors: True,
  )
}

/// Start a new `GleedocConfig` builder using the same defaults as
/// [`default`](#default). Intended to be the entry point of the builder
/// pipeline:
///
/// ## Example
///
/// ```gleam
/// gleedoc.new()
/// |> gleedoc.with_source_dir("src")
/// |> gleedoc.run
/// ```
pub fn new() -> GleedocConfig {
  default()
}

/// Set the directory `gleedoc` reads source files from.
pub fn with_source_dir(
  config: GleedocConfig,
  source_dir: String,
) -> GleedocConfig {
  GleedocConfig(..config, source_dir: source_dir)
}

/// Set the directory `gleedoc` writes generated tests to.
pub fn with_output_dir(
  config: GleedocConfig,
  output_dir: String,
) -> GleedocConfig {
  GleedocConfig(..config, output_dir: output_dir)
}

/// Replace the list of extra imports added to every generated test file.
///
/// To add a single import instead of replacing the whole list, use
/// [`add_extra_import`](#add_extra_import).
pub fn with_extra_imports(
  config: GleedocConfig,
  extra_imports: List(String),
) -> GleedocConfig {
  GleedocConfig(..config, extra_imports: extra_imports)
}

/// Add a single import to `extra_imports`. Convenient when chaining
/// multiple imports through the builder pipeline.
///
/// ## Example
///
/// ```gleam
/// gleedoc.new()
/// |> gleedoc.add_extra_import("gleam/int")
/// |> gleedoc.add_extra_import("gleam/string")
/// ```
pub fn add_extra_import(
  config: GleedocConfig,
  import_path: String,
) -> GleedocConfig {
  GleedocConfig(
    ..config,
    extra_imports: config.extra_imports |> list.prepend(import_path),
  )
}

/// Set whether generated test files should be preserved in `output_dir`
/// after doc tests finish.
pub fn with_preserve_tests(
  config: GleedocConfig,
  preserve_tests: Bool,
) -> GleedocConfig {
  GleedocConfig(..config, preserve_tests: preserve_tests)
}

/// Set whether each generated `assert` should be annotated with
/// `as "file:line"`, so test failures are reported against the original
/// source file and line.
pub fn with_source_mapped_errors(
  config: GleedocConfig,
  source_mapped_errors: Bool,
) -> GleedocConfig {
  GleedocConfig(..config, source_mapped_errors: source_mapped_errors)
}

/// Entry point for `gleam run -m gleedoc`.
/// It's essentially executing the `run` function using the `default` config
/// with `preserve_tests` set to `True`.
///
/// ```gleam
/// let config = GleedocConfig(..default(), preserve_tests: True)
/// ```
pub fn main() -> Nil {
  let config = GleedocConfig(..default(), preserve_tests: True)

  case run(config) {
    Ok(Nil) -> Nil
    Error(snag) -> panic as snag.issue
  }
}

/// Run `gleedoc` on a project, extracting doc tests from source files and generating
/// test files in the output directory.
///
/// ## Example
///
/// ```gleam
/// import gleedoc
///
/// pub fn main() {
///   let config =
///     gleedoc.GleedocConfig(
///       output_dir: "test/integration",
///       source_dir: "dev/fixtures",
///       extra_imports: ["gleam/int"],
///       preserve_tests: True,
///       source_mapped_errors: True,
///     )
///   let assert Ok(_) = gleedoc.run(config)
/// }
/// ```
pub fn run(config: GleedocConfig) -> Result(Nil, snag.Snag) {
  // Find all gleam source files
  use files <- result.try(find_gleam_files(config.source_dir))

  // Extract doc blocks from all files
  use doc_blocks <- result.try(
    files
    |> list.try_map(extract.doc_blocks_from_file)
    |> result.map(list.flatten),
  )

  // Extract gleam code blocks from doc comments
  let code_blocks = parse.extract_gleam_blocks(doc_blocks)

  case code_blocks {
    [] -> {
      // Nothing to do
      Ok(Nil)
    }
    blocks -> {
      // Clean old generated tests first
      use _ <- result.try(config.output_dir |> remove_doc_tests)

      // Generate new test files
      let gen_config =
        Config(
          output_dir: config.output_dir,
          extra_imports: config.extra_imports,
          source_mapped_errors: config.source_mapped_errors,
        )
      use _ <- result.try(generate.generate_tests(blocks, gen_config))

      // Format new test files
      use _ <- result.try(generate.format_tests(config.output_dir))

      Ok(Nil)
    }
  }
}

/// Run `gleedoc` with `gleeunit.main`, so one `gleam test` command will
/// take care of both doc tests and unit tests.
///
/// ## Example
///
/// ```gleam
/// import gleedoc
/// import gleeunit
///
/// pub fn main() {
///   gleedoc.default() |> gleedoc.run_with(gleeunit.main)
/// }
/// ```
pub fn run_with(config: GleedocConfig, test_main: fn() -> Nil) -> Nil {
  run_with_inner(config, test_main)
}

// Because `gleam test` does not pick up newly-generated test files within the
// same compilation, this function uses a two-pass strategy controlled by the
// `GLEEDOC_GENERATION_RUNNING` environment variable:
// 1. First pass (env var unset): generate the test files, set the env var,
//    then re-invoke `gleam test` via `shellout`.
//    `gleam test` does not forward its own `--target` and `--runtime` flags
//    to the program, so they are derived from the platform the first pass is
//    running on. The original process does not run `test_main` itself.
// 2. Second pass (env var set): skip generation, unset the env var, and
//    invoke `test_main` directly so the freshly-generated tests run.
fn run_with_inner(config: GleedocConfig, test_main: fn() -> Nil) -> Nil {
  case envoy.get(test_generation_running) {
    // Second pass: tests have been generated, just run them.
    Ok(_) -> {
      envoy.unset(test_generation_running)
      test_main()
    }

    // First pass: generate tests then re-invoke `gleam test`.
    Error(_) -> {
      case run(config) {
        Error(snag) -> panic as snag.issue
        Ok(Nil) -> {
          let command_args = ["test", ..platform.gleam_flags()]
          let command_opts = [
            LetBeStdout,
            LetBeStderr,
            SetEnvironment([#(test_generation_running, "true")]),
          ]
          let result =
            command_args
            |> shellout.command(
              run: "gleam",
              with: _,
              in: ".",
              opt: command_opts,
            )

          case result {
            Ok(_) -> remove_doc_test_folder(config)
            Error(#(status, message)) -> {
              case message {
                "" -> Nil
                _ -> io.println(message)
              }
              shellout.exit(status)
            }
          }
        }
      }
    }
  }
}

fn find_gleam_files(source_dir: String) -> Result(List(String), snag.Snag) {
  find_gleam_files_loop(source_dir, [])
}

/// Best-effort cleanup of generated test files.
fn remove_doc_tests(output_dir: String) -> Result(Nil, snag.Snag) {
  let dir = filepath.join(output_dir, "gleedoc")
  case simplifile.read_directory(dir) {
    Ok(files) -> {
      files
      |> list.filter(fn(f) { f |> string.ends_with("_gleedoc_test.gleam") })
      |> list.each(fn(f) {
        let path = filepath.join(dir, f)
        let _ = simplifile.delete(path)
        Nil
      })
      Ok(Nil)
    }
    // If the output dir doesn't exist, that's fine
    Error(simplifile.Enoent) -> Ok(Nil)
    Error(err) ->
      Error(snag.new(
        "Failed to clean generated files: " <> simplifile.describe_error(err),
      ))
  }
}

/// Best-effort cleanup of generated test folder after the test run.
/// When `preserve_tests` is `True`, this is a no-op.
fn remove_doc_test_folder(config: GleedocConfig) -> Nil {
  use <- bool.guard(when: config.preserve_tests, return: Nil)

  let generated_dir = config.output_dir |> filepath.join("gleedoc")

  case simplifile.delete(generated_dir) {
    Ok(_) -> Nil
    Error(simplifile.Enoent) -> Nil
    Error(err) -> {
      io.println_error(
        "Warning: failed to clean generated tests at "
        <> generated_dir
        <> ": "
        <> simplifile.describe_error(err),
      )
      Nil
    }
  }
}

fn find_gleam_files_loop(
  dir: String,
  acc: List(String),
) -> Result(List(String), snag.Snag) {
  use entries <- result.try(
    dir
    |> simplifile.read_directory
    |> result.map_error(fn(err) {
      snag.new(
        "Failed to read directory: "
        <> dir
        <> " - "
        <> simplifile.describe_error(err),
      )
    }),
  )

  entries
  |> list.try_fold(acc, fn(acc, entry) {
    let path = filepath.join(dir, entry)
    use is_dir <- result.try(
      path
      |> simplifile.is_directory
      |> result.map_error(fn(err) {
        snag.new(
          "Failed to stat: " <> path <> " - " <> simplifile.describe_error(err),
        )
      }),
    )

    case is_dir {
      True -> find_gleam_files_loop(path, acc)
      False -> {
        case string.ends_with(path, ".gleam") {
          True -> Ok([path, ..acc])
          False -> Ok(acc)
        }
      }
    }
  })
}

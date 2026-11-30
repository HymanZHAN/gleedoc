import gleedoc
import simplifile

pub fn clean_generated_test() {
  let output_dir = "build/gleedoc_cleanup_test"
  let generated_dir = output_dir <> "/gleedoc"
  let fake_path = generated_dir <> "/fake_gleedoc_test.gleam"
  let assert Ok(_) = simplifile.create_directory_all(generated_dir)
  let assert Ok(_) = simplifile.write(fake_path, "// fake")

  let config =
    gleedoc.new()
    |> gleedoc.with_source_dir("dev/fixtures")
    |> gleedoc.with_output_dir(output_dir)

  let assert Ok(_) = gleedoc.run(config)

  let assert Ok(False) = simplifile.is_file(fake_path)
  let assert Ok(_) = simplifile.delete(output_dir)
}

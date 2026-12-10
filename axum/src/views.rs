/// The MiniJinja environment. Templates ending in `.html` are HTML-escaped (MiniJinja's default
/// auto-escape rule), the same way laravel-rust's views are.
pub fn environment() -> minijinja::Environment<'static> {
    let mut environment = minijinja::Environment::new();
    environment
        .add_template("fortunes.html", include_str!("../templates/fortunes.html"))
        .expect("templates/fortunes.html is a valid template");

    environment
}

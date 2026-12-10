use laravel::model::model;

#[model(table = "fortune")]
pub struct Fortune {
    pub id: u32,
    pub message: String,
}

use laravel::model::model;

#[model(table = "world")]
pub struct World {
    pub id: u32,
    #[column("randomNumber")]
    #[serde(rename = "randomNumber")]
    pub random_number: i32,
}

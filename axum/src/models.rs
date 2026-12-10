use diesel::prelude::*;
use serde::Serialize;

use crate::schema::{fortune, world};

#[derive(Clone, Debug, PartialEq, Eq, Queryable, Selectable, Serialize)]
#[diesel(table_name = world, check_for_backend(diesel::mysql::Mysql))]
pub struct World {
    pub id: u32,
    #[serde(rename = "randomNumber")]
    pub random_number: i32,
}

#[derive(Clone, Debug, PartialEq, Eq, Queryable, Selectable, Serialize)]
#[diesel(table_name = fortune, check_for_backend(diesel::mysql::Mysql))]
pub struct Fortune {
    pub id: u32,
    pub message: String,
}

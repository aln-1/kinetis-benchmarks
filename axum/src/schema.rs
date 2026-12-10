//! The tables in `schema/seed.sql`.

diesel::table! {
    world (id) {
        id -> Unsigned<Integer>,
        #[sql_name = "randomNumber"]
        random_number -> Integer,
    }
}

diesel::table! {
    fortune (id) {
        id -> Unsigned<Integer>,
        message -> Text,
    }
}

package models

// World is a row of the world table. The schema predates Laravel's naming
// conventions (worlds, random_number), so the names are set explicitly.
type World struct {
	ID           int64 `json:"id"`
	RandomNumber int64 `json:"randomNumber" db:"randomNumber"`
}

func (World) TableName() string {
	return "world"
}

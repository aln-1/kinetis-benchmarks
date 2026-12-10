package models

// Fortune is a row of the fortune table.
type Fortune struct {
	ID      int64  `json:"id"`
	Message string `json:"message"`
}

func (Fortune) TableName() string {
	return "fortune"
}

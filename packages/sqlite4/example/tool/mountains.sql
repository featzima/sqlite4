-- Makes the database that the app shows: sqlite3 assets/mountains.db < tool/mountains.sql
CREATE TABLE mountain(
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  height INTEGER NOT NULL, -- in metres
  climbed INTEGER          -- the year of the first ascent
);
INSERT INTO mountain(name, height, climbed) VALUES
  ('Mount Everest', 8849, 1953),
  ('K2', 8611, 1954),
  ('Kangchenjunga', 8586, 1955),
  ('Lhotse', 8516, 1956),
  ('Makalu', 8485, 1955),
  ('Cho Oyu', 8188, 1954),
  ('Dhaulagiri', 8167, 1960),
  ('Manaslu', 8163, 1956),
  ('Nanga Parbat', 8126, 1953),
  ('Annapurna', 8091, 1950),
  ('Gasherbrum I', 8080, 1958),
  ('Broad Peak', 8051, 1957),
  ('Gasherbrum II', 8035, 1956),
  ('Shishapangma', 8027, 1964);

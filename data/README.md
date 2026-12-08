# Data

The dataset is not included. The analysis expects `data/song_data.csv`, the Spotify audio-features table supplied by the module (18,835 rows, 15 columns): `song_name`, `song_popularity`, `Duration_ms`, `Acousticness`, `Danceability`, `Energy`, `Instrumentalness`, `Key`, `Liveness`, `Loudness`, `Audio_mode`, `Speechiness`, `Tempo`, `Time_signature` and `Audio_valence`. Git ignores this file.

To reuse the code with a different public dataset, rename its columns to match. `read_songs()` stops with a clear message if any column is missing.

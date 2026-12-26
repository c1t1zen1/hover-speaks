# Note on ground-holo4-27b.txt (added 25 December 2026)

The recorded result is left as it was. Its 6 misses out of 30 come from 6 wrong answer boxes in the test set of that day,
not from the clicks. Each was checked on the committed screenshots and on the page rebuilt with `bench/ground/make_tasks.py`.

| Task (both screen sizes) | The box was on | The click was on |
| --- | --- | --- |
| Onglet Modifier | the next tab, "Modifier le code" (`#ca-edit` in French) | "Modifier" |
| Thème Sombre | the words of the choice, without its radio button | the radio button |
| Taille du texte Grande | the words of the choice, without its radio button | the radio button |

With the corrected boxes in `bench/ground/tasks.json`, all 6 recorded points fall inside their boxes. So the 6 misses say
nothing against the model's aim. This is a re-reading of one recorded run, not a new measurement: run it again for a score.
The run also used a slightly different copy of the GitHub page than the one committed (the "Actions" boxes differ), so its
other 24 hits cannot all be replayed on the committed set. The two radio boxes now start at the button.

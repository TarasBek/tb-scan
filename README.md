# TB Scan

Програма для macOS (Apple Silicon) для сканера **Canon CanoScan LiDE 210** через SANE.

- сканування в пул, поворот, вибір рамкою / Shift / Cmd+A, збереження вибраних у PDF
- кнопки на сканері (PDF, FINISH, AUTO SCAN, COPY, E-MAIL), налаштовуються в програмі
- оновлення однією кнопкою «Оновити»

## Встановлення (один раз)

Відкрий Термінал і встав:

```
curl -fsSL https://raw.githubusercontent.com/TarasBek/tb-scan/main/update.sh | bash
```

Скрипт поставить Homebrew і `sane-backends` (якщо їх немає), збере програму й покладе її в «Програми».

## Оновлення

У програмі кнопка **«Оновити»** вгорі праворуч. Журнал: `~/Library/Logs/TBScan-update.log`.

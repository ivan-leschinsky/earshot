# Без App Sandbox, Hardened Runtime, подпись Apple Development

**Решение.** Приложение не в песочнице, с Hardened Runtime и entitlement `com.apple.security.device.audio-input`.
Подписывается сертификатом "Apple Development" из связки ключей.

**Почему.** Распространение не через App Store. Process tap с aggregate device в песочнице официально не описан,
а отладка TCC внутри контейнера отнимает время без пользы для единственного пользователя. Подпись постоянным
сертификатом (а не ad-hoc) нужна, чтобы macOS не спрашивала разрешения на микрофон заново после каждой сборки:
TCC привязывает разрешение к designated requirement подписи.

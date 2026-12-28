import Foundation

/// Очікування в `--selftest`. Дії програми виконуються таймерами `after`, а на повільній чи зайнятій машині таймери запізнюються,
/// тому тест не може покладатися на те, що за фіксований час за годинником усе вже спрацювало.

private func turnRunLoop() { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.003)) }

/// Чекає саму подію, не довше за `timeout`. Результат перевіряє виклик: після тайм-ауту перевірка просто не пройде.
@discardableResult
func waitFor(timeout: Double = 10, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while !done() && Date() < end { turnRunLoop() }
    return done()
}

/// Пауза «на `t` секунд» за таймерами програми, а не за годинником: чотири власні таймери поспіль, кожен — після попереднього.
/// Коли таймери точні, це ті самі `t` секунд; коли запізнюються — пауза росте разом із ними, і ланцюжок відкладених дій
/// (дебаунс → тиша → підтвердження) встигає спрацювати. Для перевірок «нічого не сталося» це теж важить: інакше вони проходили б даремно.
func settle(_ t: Double) {
    for _ in 0..<4 {
        var fired = false
        _ = after(t / 4) { fired = true }
        waitFor { fired }
    }
}

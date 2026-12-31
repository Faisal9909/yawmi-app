import AppIntents

// أوامر يومي في Siri وSpotlight وتطبيق الاختصارات (ويمكن ربطها بزر الإجراء).
// كل عبارة يجب أن تحتوي اسم التطبيق، ويسألك Siri عن اسم المهمة بعدها.

struct YawmiShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: [
                "أضف مهمة في \(.applicationName)",
                "اضف مهمة في \(.applicationName)",
                "مهمة جديدة في \(.applicationName)",
                "\(.applicationName) أضف مهمة",
            ],
            shortTitle: "أضف مهمة",
            systemImageName: "plus.circle.fill"
        )

        AppShortcut(
            intent: AddToTodayIntent(),
            phrases: [
                "أضف مهمة لليوم في \(.applicationName)",
                "مهمة لليوم في \(.applicationName)",
            ],
            shortTitle: "مهمة لليوم",
            systemImageName: "sun.max"
        )

        AppShortcut(
            intent: OpenQuickAddIntent(),
            phrases: [
                "إضافة سريعة في \(.applicationName)",
                "افتح الإضافة في \(.applicationName)",
            ],
            shortTitle: "إضافة سريعة",
            systemImageName: "square.and.pencil"
        )

        AppShortcut(
            intent: NextTaskIntent(),
            phrases: [
                "ما مهمتي التالية في \(.applicationName)",
                "المهمة التالية في \(.applicationName)",
                "\(.applicationName) ما التالي",
            ],
            shortTitle: "المهمة التالية",
            systemImageName: "clock"
        )
    }
}

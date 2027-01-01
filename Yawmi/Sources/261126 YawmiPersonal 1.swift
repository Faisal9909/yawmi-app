import SwiftUI

enum DayDisposition: String, CaseIterable, Identifiable {
    case tomorrow, week, drop
    var id: Self { self }
    var label: String {
        switch self {
        case .tomorrow: return "غدًا"
        case .week: return "هذا الأسبوع"
        case .drop: return "لم تعد مطلوبة اليوم"
        }
    }
}

extension AppModel {
    func saveTemplate(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let plan, !name.isEmpty else { return }
        var ids: [UUID] = []
        for id in plan.blocks.filter({ !$0.isTravel }).sorted(by: { $0.start < $1.start }).map(\.taskID)
            + plan.tray + plan.done + plan.deferred.keys.sorted(by: { $0.uuidString < $1.uuidString })
            where !ids.contains(id) {
            ids.append(id)
        }
        var durations: [UUID: Int] = [:]
        for id in ids {
            let scheduled = plan.blocks.filter { $0.taskID == id && !$0.isTravel }.reduce(0) { $0 + $1.minutes }
            durations[id] = scheduled > 0 ? scheduled : (plan.deferred[id]?.minutes ?? (plan.done.contains(id) ? state.personal.lastDuration(id) ?? trayMinutes(id) : trayMinutes(id)))
        }
        update { state in
            state.personal.templates.append(DayTemplate(name: name, start: DayMath.minuteOfDay(plan.start),
                                                        end: DayMath.minuteOfDay(plan.end), tasks: ids, minutes: durations))
        }
    }

    func pin(_ blockID: UUID) {
        update { state in
            guard let i = state.plan?.blocks.firstIndex(where: { $0.id == blockID }) else { return }
            state.plan?.blocks[i].isPinned.toggle()
        }
    }

    func finishPart(_ block: PlannedBlock) {
        guard block.part != nil,
              plan?.blocks.contains(where: { $0.taskID == block.taskID && !$0.isTravel && $0.id != block.id }) == true else {
            complete(block.taskID)
            return
        }
        removeBlock(block.id)
        manualFeedback = "أنجزت هذا الجزء. بقيت الأجزاء الأخرى في الجدول."
    }

    func delay(_ block: PlannedBlock, untilPrayer: Bool, now: Date = Date()) {
        guard let plan, !plan.isClosed else { return }
        let after: Date
        if untilPrayer {
            guard let prayer = prayers(in: plan.window).filter({ $0.end > now }).min(by: { $0.end < $1.end }) else {
                notice = UserNotice(message: "لا توجد صلاة قادمة ضمن نافذة اليوم.")
                return
            }
            after = prayer.end
        } else {
            after = max(now, block.start).addingTimeInterval(15 * 60)
        }
        let start = DayMath.roundUp(after, step: 5)
        guard retime(block.id, start: start, minutes: block.minutes) else { return }
        update { state in
            guard var current = state.plan, current.id == plan.id else { return }
            let previous = current.deferred[block.taskID]
            current.deferred[block.taskID] = DayDeferral(
                label: "اليوم، \(Fmt.time(start))", minutes: block.minutes,
                blockID: block.id, previousStart: previous?.blockID == block.id ? previous?.previousStart : block.start,
                postponedStart: start
            )
            state.plan = current
            state.personal.record(PlanningSignal(kind: .deferred, task: block.taskID, day: plan.dayKey,
                                                 minute: DayMath.minuteOfDay(start)))
        }
    }

    func closeDay(_ choices: [UUID: DayDisposition], planID: UUID, closing: Bool = true) {
        update { state in
            guard var plan = state.plan, plan.id == planID, !plan.isClosed else { return }
            let tomorrow = DayMath.dayKey(DayMath.addDays(1, to: plan.start))
            for (id, disposition) in choices {
                guard let index = state.tasks.firstIndex(where: { $0.id == id }) else { continue }
                let original = state.tasks[index]
                let duration = plan.blocks.filter { $0.taskID == id && !$0.isTravel }.reduce(0) { $0 + $1.minutes }
                var deferral = DayDeferral(
                    label: disposition.label, minutes: duration > 0 ? duration : (plan.trayMinutes[id.uuidString] ?? state.duration(of: original) ?? 30),
                    previousList: original.listID, previousDeferredUntil: state.personal.deferredUntil[id]
                )
                switch disposition {
                case .tomorrow:
                    state.personal.deferredUntil[id] = tomorrow
                case .week:
                    state.personal.deferredUntil.removeValue(forKey: id)
                    if !state.tasks[index].isRecurring, let week = state.listID(.week) {
                        state.tasks[index].listID = week
                    }
                case .drop:
                    state.personal.deferredUntil.removeValue(forKey: id)
                    if !state.tasks[index].isRecurring, let later = state.listID(.later) {
                        state.tasks[index].listID = later
                    }
                }
                deferral.movedToList = state.tasks[index].listID
                plan.deferred[id] = deferral
                state.personal.record(PlanningSignal(kind: .deferred, task: id, day: plan.dayKey))
                plan.blocks.removeAll { $0.taskID == id }
                plan.tray.removeAll { $0 == id }
                plan.trayReasons.removeValue(forKey: id.uuidString)
                plan.trayMinutes.removeValue(forKey: id.uuidString)
            }
            if closing {
                plan.isClosed = true
                plan.blocks.removeAll { $0.isTravel && $0.start >= Date() }
            }
            state.plan = plan
        }
    }

    func restoreCompletedToday(_ id: UUID, planID: UUID) {
        guard let plan, plan.id == planID, plan.done.contains(id), !plan.isClosed else { return }
        if undo?.taskID == id, undo?.previous.plan?.id == planID {
            performUndo()
            return
        }
        update { state in
            guard var current = state.plan, current.id == planID,
                  let i = state.tasks.firstIndex(where: { $0.id == id }) else { return }
            if state.tasks[i].lastDoneDay == current.dayKey { state.tasks[i].lastDoneDay = nil }
            state.tasks[i].isDone = false
            state.tasks[i].doneAt = nil
            let minutes = state.personal.signals.last(where: { $0.kind == .completed && $0.task == id && $0.day == current.dayKey })?.minutes
            state.personal.signals.removeAll { $0.kind == .completed && $0.task == id && $0.day == current.dayKey }
            state.outcomes[current.dayKey]?.removeValue(forKey: id.uuidString)
            current.done.removeAll { $0 == id }
            current.deferred.removeValue(forKey: id)
            if !current.tray.contains(id) { current.tray.append(id) }
            current.trayMinutes[id.uuidString] = minutes ?? current.trayMinutes[id.uuidString] ?? state.duration(of: state.tasks[i]) ?? 30
            current.trayReasons[id.uuidString] = "أعيدت من سجل اليوم. اختر وقتها في الجدول."
            state.plan = current
        }
    }

    func restoreDeferredToday(_ id: UUID, planID: UUID) {
        guard let plan, plan.id == planID, !plan.isClosed, !plan.done.contains(id),
              let deferral = plan.deferred[id] else { return }
        if let blockID = deferral.blockID,
           let block = plan.blocks.first(where: { $0.id == blockID }),
           block.start == deferral.postponedStart, let start = deferral.previousStart {
            guard retime(blockID, start: start, minutes: block.minutes) else { return }
        }
        update { state in
            guard var current = state.plan, current.id == planID,
                  let i = state.tasks.firstIndex(where: { $0.id == id }) else { return }
            if let previous = deferral.previousList, state.tasks[i].listID == deferral.movedToList,
               state.list(previous) != nil { state.tasks[i].listID = previous }
            if deferral.blockID == nil {
                state.personal.deferredUntil[id] = deferral.previousDeferredUntil
                if !current.tray.contains(id) && !current.blocks.contains(where: { $0.taskID == id && !$0.isTravel }) {
                    current.tray.append(id)
                    current.trayMinutes[id.uuidString] = deferral.minutes
                    current.trayReasons[id.uuidString] = "أعيدت من سجل اليوم. اختر وقتها في الجدول."
                }
            }
            current.deferred.removeValue(forKey: id)
            state.personal.signals.removeAll { $0.kind == .deferred && $0.task == id && $0.day == current.dayKey }
            state.plan = current
        }
    }

    func splitProposal(_ task: TaskItem, now: Date = Date()) -> [PlannedBlock] {
        guard !task.isFixed, !task.hostsOthers, !task.atDayEnd, let plan, !plan.isClosed,
              plan.tray.contains(task.id) else { return [] }
        let total = trayMinutes(task.id)
        guard total >= 30 else { return [] }
        let start = max(plan.start, DayMath.roundUp(now, step: Scheduler.startStep))
        let occupied = busy(in: plan.window, includeBlocks: true)
        let slots = Scheduler.free(in: Interval(start: start, end: plan.end), busy: occupied).map { slot in
            Interval(start: DayMath.roundUp(slot.start, step: Scheduler.startStep), end: slot.end)
        }.filter { $0.minutes >= 15 }
        for (index, first) in slots.enumerated() {
            for second in slots.dropFirst(index + 1) {
                let firstMinutes = min(first.minutes, total - 15)
                let secondMinutes = total - firstMinutes
                guard second.minutes >= secondMinutes else { continue }
                let color = state.colorIndex(of: task)
                return [
                    PlannedBlock(taskID: task.id, title: task.title, start: first.start, minutes: firstMinutes, colorIndex: color, part: 1),
                    PlannedBlock(taskID: task.id, title: task.title, start: second.start, minutes: secondMinutes, colorIndex: color, part: 2)
                ]
            }
        }
        return []
    }

    func applySplit(_ proposal: [PlannedBlock], planID: UUID) {
        guard var p = plan, p.id == planID, !p.isClosed, let taskID = proposal.first?.taskID,
              p.tray.contains(taskID), proposal.count == 2 else { return }
        guard proposal.allSatisfy({ $0.taskID == taskID && $0.start >= Date() }),
              proposal.reduce(0, { $0 + $1.minutes }) == trayMinutes(taskID) else {
            notice = UserNotice(message: "تغير وقت اليوم أو مدة المهمة. اعرض اقتراح التقسيم من جديد.")
            return
        }
        p.blocks += proposal
        guard placementIssue(p, changed: Set(proposal.map(\.id))) == nil else {
            notice = UserNotice(message: "تغيرت الفراغات. اعرض اقتراح التقسيم من جديد.")
            return
        }
        p.tray.removeAll { $0 == taskID }
        p.trayReasons.removeValue(forKey: taskID.uuidString)
        update { $0.plan = p }
    }
}

struct CloseDayView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let plan: DayPlan
    @State private var choices: [UUID: DayDisposition] = [:]

    private var tasks: [TaskItem] {
        var seen = Set<UUID>()
        return (plan.blocks.filter { !$0.isTravel }.map(\.taskID) + plan.tray)
            .filter { seen.insert($0).inserted }.compactMap { model.state.task($0) }
    }

    var body: some View {
        NavigationStack {
            Form {
                if tasks.isEmpty { Text("لا توجد مهام متبقية.") }
                ForEach(tasks) { task in
                    Picker(task.title, selection: Binding(get: { choices[task.id] ?? .tomorrow },
                                                         set: { choices[task.id] = $0 })) {
                        ForEach(DayDisposition.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                }
                Text("المهام غير المتكررة التي لم تعد مطلوبة تنتقل إلى «لاحقًا». تستمر المهام المتكررة حسب مواعيدها.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("إقفال اليوم")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("أقفل اليوم") {
                        let decisions = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, choices[$0.id] ?? .tomorrow) })
                        model.closeDay(decisions, planID: plan.id)
                        dismiss()
                    }
                }
            }
        }
    }
}

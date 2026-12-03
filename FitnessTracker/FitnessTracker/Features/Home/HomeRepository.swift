import Foundation
import OSLog

@MainActor
final class HomeRepository {
    private let apiClient: any APIClientProtocol

    init(apiClient: any APIClientProtocol) {
        self.apiClient = apiClient
    }

    // MARK: - Active program / workout
    // Server returns 404 when nothing is active. Map that to nil so the VM
    // can render the empty-state UI without treating it as an error.

    func fetchActiveUserProgram() async throws -> ActiveUserProgramDTO? {
        do {
            let dto: ActiveUserProgramDTO = try await apiClient.send(.getActiveUserProgram)
            // The server matches on isActive alone, and until its reconcile
            // migration lands an old row can be isActive yet completed. A
            // finished run is never the active program.
            guard dto.isActive, dto.completedAt == nil else { return nil }
            return dto
        } catch let error where Self.isNotFound(error) {
            return nil
        }
    }

    func fetchActiveWorkout() async throws -> ActiveWorkoutResponseDTO? {
        do {
            let dto: ActiveWorkoutResponseDTO = try await apiClient.send(.getActiveWorkout)
            return dto
        } catch let error where Self.isNotFound(error) {
            return nil
        }
    }

    // MARK: - Sessions / scheduled workouts

    func fetchActiveProgramSessions() async throws -> [ActiveProgramSessionDTO] {
        do {
            let response: ActiveProgramSessionsResponseDTO = try await apiClient.send(.getActiveProgramSessions)
            return response.sessions
        } catch let error where Self.isNotFound(error) {
            // No active program → no sessions. Surface as empty rather than error.
            return []
        }
    }

    /// With `userProgramId` nil, the calendar form: everything the caller has
    /// scheduled, program days of every run and standalone workouts.
    func fetchScheduledWorkouts(
        userProgramId: String? = nil,
        from: Date? = nil,
        to: Date? = nil
    ) async throws -> [ScheduledWorkoutDTO] {
        let response: ScheduledWorkoutsResponseDTO = try await apiClient.send(
            .getScheduledWorkouts(userProgramId: userProgramId, from: from, to: to)
        )
        return response.scheduledWorkouts
    }

    // MARK: - Mutations

    @discardableResult
    func scheduleWorkout(
        userProgramId: String,
        weekNumber: Int,
        dayNumber: Int,
        scheduledDate: CalendarDay
    ) async throws -> ScheduledWorkoutDTO {
        let response: ScheduleWorkoutResponseDTO = try await apiClient.send(
            .scheduleWorkout(ScheduleWorkoutBody(
                userProgramId: userProgramId,
                weekNumber: weekNumber,
                dayNumber: dayNumber,
                scheduledDate: scheduledDate
            ))
        )
        return response.scheduledWorkout
    }

    /// Schedules a standalone workout (curated, or the caller's own custom
    /// one). 409 when the caller already has a standalone workout that date.
    @discardableResult
    func scheduleStandaloneWorkout(id: String, scheduledDate: CalendarDay) async throws -> ScheduledWorkoutDTO {
        let response: ScheduleWorkoutResponseDTO = try await apiClient.send(
            .scheduleWorkout(ScheduleWorkoutBody(standaloneWorkoutId: id, scheduledDate: scheduledDate))
        )
        return response.scheduledWorkout
    }

    func unscheduleWorkout(id: String) async throws {
        try await apiClient.send(.unscheduleWorkout(id: id))
    }

    @discardableResult
    func startWorkout(weekNumber: Int? = nil, dayNumber: Int? = nil) async throws -> StartWorkoutResponseDTO {
        let body: CreateWorkoutBody?
        if let weekNumber, let dayNumber {
            body = CreateWorkoutBody(weekNumber: weekNumber, dayNumber: dayNumber)
        } else {
            body = nil
        }
        return try await apiClient.send(.createWorkout(body))
    }

    // MARK: - Helpers
    private static func isNotFound(_ error: any Error) -> Bool {
        guard let apiError = error as? APIError else { return false }
        if case .httpError(let statusCode, _, _) = apiError, statusCode == 404 {
            return true
        }
        return false
    }
}

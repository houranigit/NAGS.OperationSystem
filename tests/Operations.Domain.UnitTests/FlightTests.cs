using MasterData.Contracts.Seeding;
using Operations.Domain.Flights;
using Operations.Domain.ValueObjects;
using Shouldly;

namespace Operations.Domain.UnitTests;

public sealed class FlightTests
{
    private static Flight ScheduleFlight(params ServiceSnapshot[] services) =>
        Flight.ScheduleNew(TestData.Customer(), TestData.Station(), TestData.OperationType(), TestData.FlightNo(),
            TestData.Schedule(), null, services, [], Guid.NewGuid(), TestData.Now).Value;

    [Fact]
    public void ScheduleNew_StoresPlanningListsDirectly_WithoutDuplicates()
    {
        var service = TestData.Service();
        var employee = TestData.Staff();
        var flight = Flight.ScheduleNew(TestData.Customer(), TestData.Station(), TestData.OperationType(), TestData.FlightNo(),
            TestData.Schedule(), TestData.AircraftType(), [service, service], [employee, employee], Guid.NewGuid(), TestData.Now).Value;

        flight.FlightNumber?.Value.ShouldBe("SV 1020");
        flight.PlannedServices.ShouldHaveSingleItem().Service.ShouldBe(service);
        flight.AssignedEmployees.ShouldHaveSingleItem().Employee.ShouldBe(employee);
        flight.AircraftType.ShouldNotBeNull();
        flight.CreatedAtUtc.ShouldBe(TestData.Now);
    }

    [Fact]
    public void ScheduleNew_WithoutServices_IsRejected()
    {
        var result = Flight.ScheduleNew(TestData.Customer(), TestData.Station(), TestData.OperationType(), TestData.FlightNo(),
            TestData.Schedule(), null, [], [], Guid.NewGuid(), TestData.Now);

        result.IsFailure.ShouldBeTrue();
        result.Error.Code.ShouldBe("Operations.PlannedServices.Required");
    }

    [Fact]
    public void FlightNumberAndSchedule_CanBeEdited()
    {
        var flight = ScheduleFlight(TestData.Service());
        var schedule = ScheduledTime.Create(TestData.Now.AddHours(2), TestData.Now.AddHours(3)).Value;

        flight.ChangeFlightNumber(TestData.FlightNo("999"), TestData.Now.AddMinutes(1)).IsSuccess.ShouldBeTrue();
        flight.UpdatePlanning(schedule, null, flight.PlannedServices.Select(service => service.Service).ToList(), null, TestData.Now.AddMinutes(2)).IsSuccess.ShouldBeTrue();

        flight.FlightNumber?.Value.ShouldBe("SV 999");
        flight.Schedule.ShouldBe(schedule);
        flight.UpdatedAtUtc.ShouldBe(TestData.Now.AddMinutes(2));
    }

    [Theory]
    [InlineData(null, "123/004")]
    [InlineData("5y", "5Y 123/004")]
    public void ScheduleAndChangeAllowAnIndependentCode(string? code, string expected)
    {
        var number = FlightNumber.Create(code, "123", "004").Value;
        var flight = Flight.ScheduleNew(TestData.Customer(), TestData.Station(), TestData.OperationType(), number,
            TestData.Schedule(), null, [TestData.Service()], [], Guid.NewGuid(), TestData.Now).Value;
        flight.FlightNumber?.Value.ShouldBe(expected);
        flight.ChangeFlightNumber(FlightNumber.Create("xy", "1", null).Value, TestData.Now).IsSuccess.ShouldBeTrue();
        flight.FlightNumber?.Value.ShouldBe("XY 1");
        flight.Customer.IataCode.ShouldBe("SV");
    }

    [Fact]
    public void CannotUseDepartureOnlyNonFlightNumberOnAFlight()
    {
        var number = FlightNumber.Create("XY", null, "123", false).Value;
        var flight = ScheduleFlight(TestData.Service());
        flight.ChangeFlightNumber(number, TestData.Now).IsFailure.ShouldBeTrue();
        flight.FlightNumber?.Value.ShouldBe("SV 1020");
        Flight.ScheduleNew(TestData.Customer(), TestData.Station(), TestData.OperationType(), number,
            TestData.Schedule(), null, [TestData.Service()], [], Guid.NewGuid(), TestData.Now).IsFailure.ShouldBeTrue();
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("  ")]
    public void ChangeFlightNumber_WithoutCustomerIataCode_DoesNotRequirePrefix(string? iataCode)
    {
        var flight = Flight.ScheduleNew(new CustomerSnapshot(Guid.NewGuid(), iataCode, "Customer"),
            TestData.Station(), TestData.OperationType(), FlightNumber.Create(null, "123", null).Value,
            TestData.Schedule(), null, [TestData.Service()], [], Guid.NewGuid(), TestData.Now).Value;

        var result = flight.ChangeFlightNumber(FlightNumber.Create(null, "456", null).Value, TestData.Now.AddMinutes(1));

        result.IsSuccess.ShouldBeTrue();
        flight.FlightNumber?.Value.ShouldBe("456");
    }

    [Fact]
    public void ReplacingLists_ReplacesPlanning_AndDeduplicatesStaff()
    {
        var flight = ScheduleFlight(TestData.Service());
        var service = TestData.Service();
        var employee = TestData.Staff();

        flight.UpdatePlanning(flight.Schedule, flight.AircraftType, [service], [employee, employee], TestData.Now).IsSuccess.ShouldBeTrue();

        flight.PlannedServices.ShouldHaveSingleItem().Service.ShouldBe(service);
        flight.AssignedEmployees.ShouldHaveSingleItem().Employee.ShouldBe(employee);
    }

    [Fact]
    public void InvalidPlanningUpdate_LeavesScheduleServicesAndRosterIntact()
    {
        var service = TestData.Service();
        var staff = TestData.Staff();
        var flight = Flight.ScheduleNew(TestData.Customer(), TestData.Station(), TestData.OperationType(), TestData.FlightNo(),
            TestData.Schedule(), null, [service], [staff], Guid.NewGuid(), TestData.Now).Value;
        var schedule = ScheduledTime.Create(TestData.Now.AddHours(2), TestData.Now.AddHours(3)).Value;

        var result = flight.UpdatePlanning(schedule, TestData.AircraftType(), [TestData.PerLandingService()], null, TestData.Now.AddMinutes(1));

        result.Error.Code.ShouldBe("Operations.PerLanding.AssignmentNotAllowed");
        flight.Schedule.Sta.ShouldBe(TestData.Now);
        flight.AircraftType.ShouldBeNull();
        flight.PlannedServices.ShouldHaveSingleItem().Service.ShouldBe(service);
        flight.AssignedEmployees.ShouldHaveSingleItem().Employee.ShouldBe(staff);
        flight.UpdatedAtUtc.ShouldBeNull();
    }

    [Fact]
    public void AdHocFlightRequiresScheduledAircraftAndCannotClearItAfterCreation()
    {
        var operation = new OperationTypeSnapshot(WellKnownMasterDataIds.AdHocOperationType, "AdHoc");
        var creator = Guid.NewGuid();
        var scheduledType = TestData.AircraftType();
        var missing = Flight.CreateAdHoc(TestData.Customer(), TestData.Station(), operation, TestData.FlightNo(),
            TestData.Schedule(), null, creator, TestData.Now, Guid.NewGuid(), new string('A', 64));
        missing.Error.Code.ShouldBe("Operations.Flight.AircraftTypeRequired");

        var flight = Flight.CreateAdHoc(TestData.Customer(), TestData.Station(), operation, TestData.FlightNo(),
            TestData.Schedule(), scheduledType, creator, TestData.Now, Guid.NewGuid(), new string('A', 64)).Value;
        flight.UpdateAdHocDetails(flight.Customer, flight.FlightNumber, flight.Schedule, null, creator, TestData.Now.AddMinutes(1))
            .Error.Code.ShouldBe("Operations.Flight.AircraftTypeRequired");
        flight.AircraftType.ShouldBe(scheduledType);
        flight.UpdatedAtUtc.ShouldBeNull();
    }

    [Fact]
    public void ScheduleNew_RejectsAssignedStaffForAdHoc()
    {
        var operation = new OperationTypeSnapshot(WellKnownMasterDataIds.AdHocOperationType, "AdHoc");
        var result = Flight.ScheduleNew(TestData.Customer(), TestData.Station(), operation, TestData.FlightNo(),
            TestData.Schedule(), null, [TestData.Service()], [TestData.Staff()], Guid.NewGuid(), TestData.Now);

        result.Error.Code.ShouldBe("Operations.AdHoc.AssignmentsNotAllowed");
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void AdHoc_RejectsRosterChangesWithoutRelyingOnCreationFingerprint(bool withFingerprint)
    {
        var operation = new OperationTypeSnapshot(WellKnownMasterDataIds.AdHocOperationType, "AdHoc");
        var flight = withFingerprint
            ? Flight.CreateAdHoc(TestData.Customer(), TestData.Station(), operation, TestData.FlightNo(),
                TestData.Schedule(), TestData.AircraftType(), Guid.NewGuid(), TestData.Now, Guid.NewGuid(), new string('A', 64)).Value
            : Flight.ScheduleNew(TestData.Customer(), TestData.Station(), operation, TestData.FlightNo(),
                TestData.Schedule(), null, [TestData.Service()], [], Guid.NewGuid(), TestData.Now).Value;
        var employee = TestData.Staff();

        flight.ReplaceAssignedEmployees([employee], TestData.Now.AddMinutes(1)).Error.Code.ShouldBe("Operations.AdHoc.AssignmentsNotAllowed");
        flight.InviteEmployees([employee], TestData.Now.AddMinutes(1)).Error.Code.ShouldBe("Operations.AdHoc.AssignmentsNotAllowed");

        flight.AssignedEmployees.ShouldBeEmpty();
        flight.UpdatedAtUtc.ShouldBeNull();
    }

    [Fact]
    public void PerLanding_CannotHaveAssignedStaff_OrBeMixedWithOtherServices()
    {
        var flight = ScheduleFlight(TestData.PerLandingService());

        flight.IsPerLanding.ShouldBeTrue();
        flight.ReplaceAssignedEmployees([TestData.Staff()], TestData.Now).Error.Code.ShouldBe("Operations.PerLanding.AssignmentNotAllowed");
        flight.UpdatePlanning(flight.Schedule, flight.AircraftType, [TestData.PerLandingService(), TestData.Service()], null, TestData.Now).Error.Code.ShouldBe("Operations.PerLanding.NoMix");
        flight.PlannedServices.ShouldHaveSingleItem().IsAircraftPerLanding.ShouldBeTrue();
        flight.AssignedEmployees.ShouldBeEmpty();
    }
}

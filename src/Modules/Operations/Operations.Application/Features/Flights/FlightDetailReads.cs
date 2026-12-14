using Microsoft.EntityFrameworkCore;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

internal static class FlightDetailReads
{
    // Callers restrict the visible, untracked query to one flight or a mobile batch.
    // Each included collection costs a round trip even when every flight lacks that data.
    internal static async Task<List<Flight>> LoadAsync(IQueryable<Flight> visible, CancellationToken ct)
    {
        // Most offline search batches need only the flight and its planned services.
        // Load that single collection with the shape checks, avoiding sibling joins.
        var rows = await visible.AsSingleQuery().Include(f => f.PlannedServices).OrderBy(f => f.Id).Select(f => new
        {
            Flight = f,
            Assignments = f.AssignedEmployees.Count,
            Arrivals = f.ArrivalSubmissions.Count,
            Departures = f.DepartureSubmissions.Any(),
            Cancellations = f.CancellationSubmissions.Any(),
            Ramps = f.ReturnToRamps.Any(),
            Resources = f.Tools.Any() || f.Materials.Any() || f.GeneralSupports.Any(),
            Services = f.ServiceRecords.Any(),
            Tasks = f.TaskRecords.Any()
        }).ToDictionaryAsync(row => row.Flight.Id, ct);
        var hasOtherWork = rows.Values.Any(row => row.Departures || row.Cancellations || row.Ramps ||
            row.Resources || row.Services || row.Tasks);
        if (!hasOtherWork && rows.Values.All(row => row.Assignments == 0 && row.Arrivals == 0))
            return rows.Values.Select(row => row.Flight).ToList();

        // A single assignment or arrival per flight cannot multiply the planned service rows.
        var singleQuery = !hasOtherWork && rows.Values.All(row => row.Assignments <= 1 && row.Arrivals <= 1);
        var query = singleQuery ? visible.AsSingleQuery() : visible.AsSplitQuery();
        if (rows.Values.Any(row => row.Flight.PlannedServices.Count > 0))
            query = query.Include(f => f.PlannedServices);
        if (rows.Values.Any(row => row.Assignments > 0))
            query = query.Include(f => f.AssignedEmployees);
        if (rows.Values.Any(row => row.Arrivals > 0))
            query = query.Include(f => f.ArrivalSubmissions);
        if (rows.Values.Any(row => row.Departures))
            query = query.Include(f => f.DepartureSubmissions);
        if (rows.Values.Any(row => row.Cancellations))
            query = query.Include(f => f.CancellationSubmissions);
        if (rows.Values.Any(row => row.Ramps))
            query = query.Include(f => f.ReturnToRamps);
        if (rows.Values.Any(row => row.Resources))
            query = query.Include(f => f.Tools).Include(f => f.Materials).Include(f => f.GeneralSupports);
        if (rows.Values.Any(row => row.Services))
            query = query.Include(f => f.ServiceRecords).ThenInclude(s => s.Performers)
                .Include(f => f.ServiceRecords).ThenInclude(s => s.Attachments);
        if (rows.Values.Any(row => row.Tasks))
            query = query.Include(f => f.TaskRecords).ThenInclude(t => t.Tools)
                .Include(f => f.TaskRecords).ThenInclude(t => t.Materials)
                .Include(f => f.TaskRecords).ThenInclude(t => t.GeneralSupports)
                .Include(f => f.TaskRecords).ThenInclude(t => t.Performers)
                .Include(f => f.TaskRecords).ThenInclude(t => t.Attachments);

        var flights = await query.ToListAsync(ct);
        // Child edits advance the parent row version. If the plan became stale, reload
        // with every collection and the original visibility predicate.
        if (flights.Count != rows.Count || flights.Any(f => !rows.TryGetValue(f.Id, out var row) ||
            !f.RowVersion.AsSpan().SequenceEqual(row.Flight.RowVersion)))
            return await FlightServiceWrites.Load(visible).ToListAsync(ct);

        return flights;
    }
}

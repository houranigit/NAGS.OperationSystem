using Microsoft.EntityFrameworkCore;
using Operations.Domain.Flights;

namespace Operations.Application.Features.Flights;

internal static class FlightDetailReads
{
    // Callers restrict the visible, untracked query to one flight or a mobile batch.
    // Each included collection costs a round trip even when every flight lacks that data.
    internal static async Task<List<Flight>> LoadAsync(IQueryable<Flight> visible, CancellationToken ct)
    {
        var rows = await visible.Select(f => new
        {
            f.Id,
            f.RowVersion,
            Arrivals = f.ArrivalSubmissions.Any(),
            Departures = f.DepartureSubmissions.Any(),
            Cancellations = f.CancellationSubmissions.Any(),
            Ramps = f.ReturnToRamps.Any(),
            Resources = f.Tools.Any() || f.Materials.Any() || f.GeneralSupports.Any(),
            Services = f.ServiceRecords.Any(),
            Tasks = f.TaskRecords.Any()
        }).ToDictionaryAsync(row => row.Id, ct);
        if (rows.Count == 0)
            return [];

        IQueryable<Flight> query = visible.AsSplitQuery()
            .Include(f => f.PlannedServices).Include(f => f.AssignedEmployees);
        if (rows.Values.Any(row => row.Arrivals))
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
            !f.RowVersion.AsSpan().SequenceEqual(row.RowVersion)))
            return await FlightServiceWrites.Load(visible).ToListAsync(ct);

        return flights;
    }
}

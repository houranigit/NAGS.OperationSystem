using PdfSharp.Drawing;

namespace Operations.Api.Exports;

internal static class StationReportIllustration
{
    public static void Draw(XGraphics graphics, double right, double top)
    {
        var state = graphics.Save();
        graphics.TranslateTransform(right - 186, top);
        graphics.IntersectClip(new XRect(0, 8, 186, 82));

        var outline = new XPen(XColor.FromArgb(0xFFCD8D96), 0.6);
        var highlight = new XPen(XColor.FromArgb(0xFFDEACB3), 0.8);
        var shadow = new XPen(XColor.FromArgb(0xFFAA6273), 0.6);
        var windows = new XSolidBrush(shadow.Color);
        var dark = new XSolidBrush(XColor.FromArgb(0xFF6A223D));
        var roof = new XSolidBrush(XColor.FromArgb(0xFF8D4056));

        // Apron lights, terminal canopies and runway markings.
        foreach (var x in new[] { 17, 42, 154, 178 })
        {
            graphics.DrawLine(shadow, x, 52, x, 78);
            graphics.DrawLine(highlight, x - 3, 52, x + 3, 52);
        }
        for (var x = 9; x < 186; x += 19)
        {
            graphics.DrawPolygon(outline, roof, [new(x, 68), new(x + 1, 56), new(x + 5, 60),
                new(x + 10, 62), new(x + 14, 61), new(x + 19, 56), new(x + 19, 68)], XFillMode.Winding);
        }
        graphics.DrawRectangle(outline, dark, 9, 67, 177, 11);
        for (var x = 13; x < 186; x += 4)
            graphics.DrawRectangle(windows, x, 69, 2.7, 5);
        for (var x = 10; x < 186; x += 19)
            graphics.DrawLine(outline, x, 67, x, 78);
        graphics.DrawLine(outline, 9, 76, 186, 76);
        graphics.DrawLine(shadow, 2, 79, 186, 79);
        for (var x = 17; x < 186; x += 28)
            graphics.DrawLine(shadow, x, 85, x + 13, 85);

        // Control tower, glazed cab and antenna.
        graphics.DrawPolygon(highlight, dark, [new(117, 78), new(119, 43), new(131, 43), new(134, 78)], XFillMode.Winding);
        for (var x = 121; x <= 129; x += 4)
            graphics.DrawLine(shadow, x, 45, x + (x - 125) * 0.29, 77);
        graphics.DrawPolygon(outline, roof, [new(120, 50), new(113, 40), new(137, 40), new(130, 50)], XFillMode.Winding);
        graphics.DrawPolygon(highlight, dark, [new(112, 41), new(108, 32), new(142, 32), new(138, 41)], XFillMode.Winding);
        for (var x = 111; x < 141; x += 4)
            graphics.DrawLine(outline, x, 32, x + (125 - x) * 0.21, 41);
        graphics.DrawLine(highlight, 111, 43, 139, 43);
        graphics.DrawPolygon(outline, roof, [new(110, 31), new(115, 27), new(135, 27), new(140, 31)], XFillMode.Winding);
        graphics.DrawLine(highlight, 106, 31, 144, 31);
        graphics.DrawRectangle(windows, 121, 23, 8, 4);
        graphics.DrawLine(highlight, 125, 14, 125, 26);
        graphics.DrawEllipse(new XSolidBrush(XColor.FromArgb(0xFFFFE8DB)), 123.8, 12.6, 2.4, 2.4);

        graphics.TranslateTransform(63, 30);
        graphics.RotateTransform(-14);
        graphics.DrawPolygon(new XSolidBrush(XColor.FromArgb(0xFFF2CED4)),
            [new(-29, 2), new(-24, 1), new(-28, -7), new(-24, -7), new(-17, -1), new(-2, -2),
             new(-10, -15), new(-5, -15), new(9, -2), new(20, -2), new(24, -1), new(27, 1),
             new(25, 2.3), new(20, 3), new(7, 3), new(-4, 13), new(-8, 13), new(-2, 3), new(-19, 3)],
            XFillMode.Winding);
        for (var x = -14; x < 20; x += 3)
            graphics.DrawEllipse(roof, x - 0.4, 0.2, 0.8, 0.8);
        graphics.Restore(state);
    }
}

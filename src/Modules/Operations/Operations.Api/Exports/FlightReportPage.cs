using PdfSharp.Drawing;

namespace Operations.Api.Exports;

internal abstract class FlightReportPage(XGraphics graphics)
{
    protected XGraphics Graphics { get; } = graphics;

    // Coordinates are in points on landscape A4, measured from the top left.
    protected const double Left = 32;
    protected const double Right = 810;
    protected const double Width = Right - Left;
    protected const int Ink = 0x192839;
    protected const int Grey = 0x536374;
    protected const int Brand = 0x792943;
    protected const int White = 0xFFFFFF;
    protected const int Border = 0xD9E1E8;
    private readonly Dictionary<(double, bool), XFont> _fonts = [];

    protected static XColor Color(int rgb) => XColor.FromArgb(0xFF000000 | (uint)rgb);
    protected static XSolidBrush Brush(int rgb) => new(Color(rgb));

    private XFont Font(double size, bool bold = false)
    {
        if (!_fonts.TryGetValue((size, bold), out var font))
        {
            font = new XFont(PdfDocumentAssets.FontFamily, size, bold ? XFontStyleEx.Bold : XFontStyleEx.Regular);
            _fonts.Add((size, bold), font);
        }
        return font;
    }

    protected double Measure(string text, double size, bool bold = false) =>
        Graphics.MeasureString(text, Font(size, bold)).Width;

    protected void Text(double x, double baseline, string text, double size, int color = Ink, bool bold = false,
        bool right = false, double maxWidth = double.MaxValue)
    {
        if (string.IsNullOrWhiteSpace(text))
            return;
        if (maxWidth < double.MaxValue && Measure(text, size, bold) > maxWidth)
        {
            // Only compact dashboard labels are shortened. The detail table wraps the full value.
            var length = FittingLength(text, maxWidth - Measure("…", size, bold), size, bold);
            text = text[..length].TrimEnd() + "…";
        }
        Graphics.DrawString(text, Font(size, bold), Brush(color), new XPoint(x, baseline),
            right ? XStringFormats.BaseLineRight : XStringFormats.BaseLineLeft);
    }

    private int FittingLength(string text, double width, double size, bool bold)
    {
        int low = 0, high = text.Length;
        while (low < high)
        {
            var mid = (low + high + 1) / 2;
            if (Measure(text[..mid], size, bold) <= width)
                low = mid;
            else
                high = mid - 1;
        }
        return low > 0 && char.IsHighSurrogate(text[low - 1]) ? low - 1 : low;
    }

    protected void Line(double x1, double y1, double x2, double y2, int color = Border, double width = 0.65) =>
        Graphics.DrawLine(new XPen(Color(color), width), x1, y1, x2, y2);

    protected IEnumerable<string> Wrap(string value, double width, double size, bool bold = false, bool separateServices = false)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            yield return "—";
            yield break;
        }

        foreach (var paragraph in value.ReplaceLineEndings("\n").Split('\n'))
        {
            var line = paragraph.Trim();
            while (Measure(line, size, bold) > width)
            {
                var fit = FittingLength(line, width, size, bold);
                var split = separateServices ? line.LastIndexOf(',', fit - 1) + 1 : 0;
                if (split == 0)
                    split = line.LastIndexOf(' ', fit);
                if (split <= 0)
                    split = fit;
                yield return line[..split].TrimEnd();
                line = line[split..].TrimStart();
            }
            yield return line;
        }
    }

    protected void DrawBrand(XImage logo)
    {
        Graphics.DrawImage(logo, Left, 21.7, 38, 41.3);
        Text(Left + 50, 33, "National Aviation Ground Support", 9.3, Brand, true);
    }

    protected void DrawBanner()
    {
        var gradient = new XLinearGradientBrush(new XPoint(Left, 130), new XPoint(Right, 130),
            Color(0x51192D), Color(0x852F48));
        Graphics.DrawRoundedRectangle(gradient, Left, 80, Width, 97, 14, 14);
        StationReportIllustration.Draw(Graphics, Right, 80);
    }

    protected void DrawMetric(int index, int count, string label, string value, string caption)
    {
        var x = 54 + index * (588.0 / count);
        if (index > 0)
            Line(x - 20, 99, x - 20, 159, 0x985369);
        Text(x, 104, label, 10.5, White, true);
        Text(x, 140, value, 32, White, true);
        Text(x, 159, caption, 8.6, 0xF5DDE1);
    }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../data/catalogs.dart';
import '../../data/operations_api.dart';
import '../../data/session.dart' show OperationsException;
import '../../ui/section_index.dart';
import '../flights/flight_labels.dart';
import 'work_projection.dart' show savedWorkNeedsReview, savedWorkSyncFailed;
import 'work_rules.dart';

String workLabel(BuildContext context, String value) {
  if (Localizations.localeOf(context).languageCode != 'ar') return value;
  if (_workArabic[value] case final translated?) return translated;
  final separator = value.indexOf(': ');
  if (separator > 0) {
    if (_workArabic[value.substring(separator + 2)] case final detail?) {
      final section = value.substring(0, separator);
      return '${_workArabic[section] ?? section} · $detail';
    }
  }
  return flightLabel(context, value);
}

const _workArabic = {
  'Save': 'حفظ',
  'Saving': 'جارٍ الحفظ',
  'Saving on this device': 'جارٍ الحفظ على هذا الجهاز',
  'Working with attachment': 'جارٍ تجهيز المرفق',
  'Cancel': 'إلغاء',
  'Done': 'تم',
  'Keep editing': 'متابعة التحرير',
  'Flight operations': 'عمليات الرحلة',
  'Flight cancellation': 'إلغاء الرحلة',
  'Work order': 'أمر العمل',
  'Work order details': 'تفاصيل أمر العمل',
  'Return to ramp': 'عودة إلى الساحة',
  'Returns to ramp': 'العودة إلى الساحة',
  'Return': 'عودة',
  'Compare saved return to ramp': 'مقارنة العودة إلى الساحة المحفوظة',
  'Review saved new return to ramp':
      'مراجعة العودة الجديدة المحفوظة إلى الساحة',
  'Review this saved return before submitting it for the flight.':
      'راجع العودة المحفوظة قبل إرسالها لهذه الرحلة.',
  'This new return could not be verified for submission. Its input remains in Sync Hub.': 'تعذّر التحقق من العودة الجديدة لإرسالها. لا تزال بياناتها محفوظة في مركز المزامنة.',
  'The return-to-ramp timeline or access changed. Reopen this review before saving.': 'تغيّر تسلسل العودة إلى الساحة أو صلاحية الوصول. أعد فتح المراجعة قبل الحفظ.',
  'Confirm this saved return after checking its arrival, departure and work.':
      'أكّد العودة المحفوظة بعد التحقق من الوصول والمغادرة والعمل.',
  'A saved service is no longer allowed for this return to ramp.':
      'لم تعد إحدى الخدمات المحفوظة مسموحًا بها لهذه العودة إلى الساحة.',
  'Recorded return': 'العودة المسجّلة',
  'Last downloaded return': 'آخر عودة تم تنزيلها',
  'Some saved and recorded fields changed. Choose which values to keep where they overlap.': 'تغيّرت بعض القيم المحفوظة والمسجّلة. اختر القيم التي تريد الاحتفاظ بها عند التعارض.',
  'Some saved changes could not be matched to this return.':
      'تعذّرت مطابقة بعض التغييرات المحفوظة مع هذه العودة.',
  'Use saved values for conflicts': 'استخدام القيم المحفوظة عند التعارض',
  'Keep recorded values for conflicts': 'الاحتفاظ بالقيم المسجّلة عند التعارض',
  'Edit recorded return': 'تعديل العودة المسجّلة',
  'The recorded return already includes these changes. You can discard the saved copy in Sync Hub.': 'تتضمن العودة المسجّلة هذه التغييرات بالفعل. يمكنك تجاهل النسخة المحفوظة من مركز المزامنة.',
  'Recorded signature will be removed': 'ستتم إزالة التوقيع المسجّل',
  'Keep recorded signature': 'الاحتفاظ بالتوقيع المسجّل',
  'View recorded signature': 'عرض التوقيع المسجّل',
  'View saved signature': 'عرض التوقيع المحفوظ',
  'Saved return': 'العودة المحفوظة',
  'A task is saved for removal.': 'حُفظ طلب إزالة مهمة.',
  'A service is saved for removal.': 'حُفظ طلب إزالة خدمة.',
  'Sync the earlier save or review it before adding work.':
      'زامن الحفظ السابق أو راجعه قبل إضافة عمل.',
  'The saved work changed. Reopen it before saving again.':
      'تغيّر العمل المحفوظ. أعد فتحه قبل الحفظ مرة أخرى.',
  'Saved work could not be verified. Check Sync Hub before editing this flight.':
      'تعذّر التحقق من العمل المحفوظ. راجع مركز المزامنة قبل تعديل هذه الرحلة.',
  'Sync the earlier actuals before removing them from these edits.':
      'زامن البيانات الفعلية السابقة قبل إزالتها من هذه التعديلات.',
  'Earlier save will retry before these edits':
      'سيُعاد إرسال الحفظ السابق قبل هذه التعديلات',
  'Check the saved return’s arrival, departure and work.':
      'تحقق من وصول العودة المحفوظة ومغادرتها والأعمال المسجّلة.',
  'The saved return changed. Reopen the flight before editing it.':
      'تغيّرت العودة المحفوظة. أعد فتح الرحلة قبل تعديلها.',
  'Remove return departure': 'إزالة مغادرة العودة إلى الساحة',
  'Remove return departure?': 'هل تريد إزالة مغادرة العودة إلى الساحة؟',
  'Saving this change will reopen the return when it synchronizes.':
      'سيؤدي حفظ هذا التغيير إلى إعادة فتح العودة عند مزامنته.',
  'The saved return changed. Reopen it before saving again.':
      'تغيّرت العودة المحفوظة. أعد فتحها قبل الحفظ مرة أخرى.',
  'This return must close before the next saved return starts.':
      'يجب إنهاء هذه العودة قبل بدء العودة المحفوظة التالية.',
  'Apply your changes to the current return below.':
      'طبّق تغييراتك على العودة الحالية أدناه.',
  'Saved signature removal': 'إزالة التوقيع المحفوظة',
  'The saved return could not be verified. Its input remains in Sync Hub.': 'تعذّر التحقق من العودة المحفوظة. لا تزال بياناتها محفوظة في مركز المزامنة.',
  'The recorded return could not be verified. Your saved input remains in Sync Hub.': 'تعذّر التحقق من العودة المسجّلة. لا تزال بياناتك محفوظة في مركز المزامنة.',
  'The recorded return changed. Reopen this review before saving.':
      'تغيّرت العودة المسجّلة. أعد فتح المراجعة قبل الحفظ.',
  'Your current flight status does not allow this return-to-ramp change.':
      'لا تسمح حالة الرحلة الحالية بهذا التغيير في العودة إلى الساحة.',
  'New AdHoc': 'AdHoc جديدة',
  'First work': 'العمل الأول',
  'Open the saved AdHoc details to check the planning and first work.':
      'افتح تفاصيل العملية المخصصة المحفوظة للتحقق من التخطيط والعمل الأول.',
  'Review saved AdHoc': 'مراجعة العملية المخصصة المحفوظة',
  'Compare saved changes': 'مقارنة التغييرات المحفوظة',
  'Compare tools': 'مقارنة الأدوات',
  'Compare materials': 'مقارنة المواد',
  'Compare general support': 'مقارنة الدعم العام',
  'Recorded resources': 'الموارد المسجّلة',
  'Saved resources': 'الموارد المحفوظة',
  'Edit recorded list': 'تعديل القائمة المسجّلة',
  'Keep recorded list': 'الاحتفاظ بالقائمة المسجّلة',
  'Apply your changes to the recorded list below.':
      'طبّق تغييراتك على القائمة المسجّلة أدناه.',
  'The recorded list will be kept.': 'سيتم الاحتفاظ بالقائمة المسجّلة.',
  'Review the recorded and saved resource lists below.':
      'راجع قوائم الموارد المسجّلة والمحفوظة أدناه.',
  'The resource lists could not be verified. Your saved input remains available in Sync Hub.': 'تعذّر التحقق من قوائم الموارد. لا يزال الإدخال محفوظًا في مركز المزامنة.',
  'This save submits the work order without adding entries.':
      'يُرسل هذا الحفظ أمر العمل دون إضافة بنود.',
  'This work order was already submitted.': 'تم إرسال أمر العمل هذا بالفعل.',
  'Offline comparison': 'مقارنة دون اتصال',
  'Last downloaded values': 'آخر القيم التي تم تنزيلها',
  'Last downloaded resources': 'آخر موارد تم تنزيلها',
  'Review downloaded work': 'مراجعة العمل الذي تم تنزيله',
  'You can review the last downloaded flight or refresh for the current version.': 'يمكنك مراجعة آخر نسخة من الرحلة تم تنزيلها أو التحديث للحصول على النسخة الحالية.',
  'Reviewing the last downloaded version. Your changes will be saved on this device.':
      'تراجع الآن آخر نسخة تم تنزيلها. ستُحفظ تغييراتك على هذا الجهاز.',
  'The downloaded flight changed. Reopen this review before saving.':
      'تغيّرت نسخة الرحلة التي تم تنزيلها. أعد فتح المراجعة قبل الحفظ.',
  'Save on this device?': 'هل تريد الحفظ على هذا الجهاز؟',
  'Save on this device': 'الحفظ على هذا الجهاز',
  'These changes use the last downloaded version. If the flight changed, Sync Hub will ask you to review them again.': 'تستند هذه التغييرات إلى آخر نسخة تم تنزيلها. إذا تغيّرت الرحلة، سيطلب منك مركز المزامنة مراجعتها مجددًا.',
  'Refresh': 'تحديث',
  'Refreshing flight': 'جارٍ تحديث الرحلة',
  'Connect and refresh to review the recorded flight.':
      'اتصل بالشبكة وحدّث البيانات لمراجعة الرحلة المسجّلة.',
  'Refresh to review the other work saved with these reports.':
      'حدّث البيانات لمراجعة الأعمال الأخرى المحفوظة مع هذه التقارير.',
  'Could not refresh this flight. Try again when connected.':
      'تعذّر تحديث الرحلة. حاول مجددًا بعد الاتصال.',
  'This flight is no longer available.': 'هذه الرحلة لم تعد متاحة.',
  'Aircraft type unavailable': 'نوع الطائرة غير متاح',
  'Saved aircraft': 'الطائرات المحفوظة',
  'Recorded': 'المسجّل',
  'Saved here': 'المحفوظ هنا',
  'Proposed': 'المقترح',
  'No report': 'لا يوجد تقرير',
  'Saved customer signature': 'توقيع العميل المحفوظ',
  'This saved report has no recorded version for comparison. Choose which values to use before saving.': 'لا توجد نسخة مسجّلة لمقارنة هذا التقرير المحفوظ. اختر القيم التي تريد استخدامها قبل الحفظ.',
  'Use saved arrival': 'استخدام الوصول المحفوظ',
  'Use saved departure': 'استخدام المغادرة المحفوظة',
  'Keep recorded arrival': 'الاحتفاظ بالوصول المسجّل',
  'Use saved work': 'استخدام العمل المحفوظ',
  'Apply saved removal': 'تطبيق الحذف المحفوظ',
  'Keep recorded work': 'الاحتفاظ بالعمل المسجّل',
  'Recorded by {name}': 'سجّل العمل {name}',
  'Updated by {name}': 'حدّث العمل {name}',
  'Remove work': 'حذف العمل',
  'No work recorded': 'لم يُسجّل عمل',
  'Another employee changed the same work fields. Compare recorded and saved values.':
      'عدّل موظف آخر حقول العمل نفسها. قارن القيم المسجّلة بالمحفوظة.',
  'The recorded work changed after this removal was saved. Check what would be removed.':
      'تغيّر العمل المسجّل بعد حفظ الحذف. راجع ما سيُحذف.',
  'This work is no longer recorded. Keep the recorded flight to release the other changes.': 'لم يعد هذا العمل مسجّلًا. احتفظ بالرحلة المسجّلة لإتاحة التغييرات الأخرى.',
  'The saved work cannot be matched to the recorded work.':
      'تعذّرت مطابقة العمل المحفوظ مع العمل المسجّل.',
  'A saved attachment is no longer available on this work item.':
      'لم يعد أحد المرفقات المحفوظة متاحًا لهذا العمل.',
  'The saved work could not be read for comparison.':
      'تعذّرت قراءة العمل المحفوظ للمقارنة.',
  'This older save has no original work for comparison. Choose which values to keep.': 'لا تتضمن هذه النسخة القديمة العمل الأصلي للمقارنة. اختر القيم التي تريد الاحتفاظ بها.',
  'Your current permissions do not allow this saved change.':
      'صلاحياتك الحالية لا تسمح بهذا التغيير المحفوظ.',
  'The recorded work changed. Reopen this review before saving.':
      'تغيّر العمل المسجّل. أعد فتح المراجعة قبل الحفظ.',
  'Keep recorded departure': 'الاحتفاظ بالمغادرة المسجّلة',
  'The recorded actuals changed. Reopen this review before saving.':
      'تغيّرت بيانات الوصول أو المغادرة المسجّلة. أعد فتح المراجعة قبل الحفظ.',
  'Saved planning': 'التخطيط المحفوظ',
  'Recorded planning': 'التخطيط المسجّل',
  'Compare planning': 'مقارنة التخطيط',
  'Selected': 'المحدّد',
  'Confirm planning and first work': 'تأكيد التخطيط والعمل الأول',
  'The confirmed planning will sync before the first work.':
      'ستتم مزامنة التخطيط المؤكّد أولاً ثم العمل الأول.',
  'The recorded planning matches.': 'التخطيط المسجّل مطابق.',
  'Choose schedule times so STD is at or after STA.':
      'اختر وقتَي الجدولة بحيث تكون المغادرة في وقت الوصول أو بعده.',
  'Choose a customer other than Unknown. Arrival Remarks cannot be edited here.':
      'اختر عميلاً غير مجهول. لا يمكن تعديل ملاحظات الوصول هنا.',
  'Use Discard planning in Sync Hub to retain the work. Add Arrival Remarks when reviewing it.': 'استخدم تجاهل التخطيط في مركز المزامنة للاحتفاظ بالعمل. أضف ملاحظات الوصول عند مراجعته.',
  'No schedule': 'لا توجد جدولة',
  'Keep saved planning': 'الاحتفاظ بالتخطيط المحفوظ',
  'Checking current planning': 'جارٍ التحقق من التخطيط الحالي',
  'The saved planning will sync before the first work.':
      'ستتم مزامنة التخطيط المحفوظ أولاً ثم العمل الأول.',
  'The recorded planning matches. The first work will sync after a final check.':
      'التخطيط المسجّل مطابق. ستتم مزامنة العمل الأول بعد التحقق النهائي.',
  'Saved planning and first work are waiting to sync.':
      'التخطيط المحفوظ والعمل الأول بانتظار المزامنة.',
  'Saved work': 'العمل المحفوظ',
  'The planning and first work are still saved on this device.':
      'لا يزال التخطيط والعمل الأول محفوظين على هذا الجهاز.',
  'The flight type is fixed once registration starts.':
      'لا يمكن تغيير نوع الرحلة بعد بدء التسجيل.',
  'Review the saved planning amendment against the registered flight.':
      'راجع تعديل التخطيط المحفوظ بمقارنته بالرحلة المسجّلة.',
  'The original registration could not be confirmed. Check Sync Hub before making another change.':
      'تعذّر تأكيد التسجيل الأصلي. تحقّق من مركز المزامنة قبل إجراء تغيير آخر.',
  'The original flight can no longer be verified for this planning amendment.':
      'لم يعد بالإمكان التحقق من الرحلة الأصلية لتطبيق تعديل التخطيط هذا.',
  'Planning is already saved.': 'تم حفظ تفاصيل التخطيط بالفعل.',
  'Planning is locked after first work is saved.':
      'لا يمكن تعديل التخطيط بعد حفظ العمل الأول.',
  'First work removed from the saved changes.':
      'تمت إزالة العمل الأول من التغييرات المحفوظة.',
  'Remove unsent arrival': 'إزالة الوصول الذي لم يُرسل',
  'Remove unsent departure': 'إزالة المغادرة التي لم تُرسل',
  'The registered flight changed online. Reopen it from Flights to check the saved work.': 'تغيّرت الرحلة المسجّلة عبر الشبكة. أعد فتحها من قائمة الرحلات لمراجعة العمل المحفوظ.',
  'This saved AdHoc changed. Reopen the current flight before saving again.': 'تغيّر سجل العملية المخصصة المحفوظ. أعد فتح الرحلة الحالية قبل الحفظ مجددًا.',
  'The type is fixed while first work is retained.':
      'لا يمكن تغيير النوع ما دام العمل الأول محفوظًا.',
  'Submit work order without entries': 'إرسال أمر العمل دون بنود',
  'Retry station check': 'إعادة التحقق من المحطة',
  'Station context is unavailable. Connect and try again.':
      'بيانات المحطة غير متوفرة. اتصل بالشبكة ثم أعد المحاولة.',
  'Your station or account cannot save AdHoc details.':
      'لا تملك محطتك أو حسابك صلاحية حفظ تفاصيل العملية المخصصة.',
  'Your station or employee details changed. Reopen this form to continue.':
      'تغيّرت تفاصيل محطتك أو بيانات الموظف. أعد فتح النموذج للمتابعة.',
  'Your current permissions cannot save this first work.':
      'صلاحياتك الحالية لا تسمح بحفظ هذا العمل الأول.',
  'This work has changed. Reopen it from Flights.':
      'تغيّر هذا العمل. أعد فتحه من قائمة الرحلات.',
  'These saved flight details changed. Reopen the current flight before saving work.':
      'تغيّرت تفاصيل الرحلة المحفوظة. أعد فتح الرحلة الحالية قبل حفظ العمل.',
  'Choose valid schedule times.': 'اختر أوقاتًا مجدولة صالحة.',
  'Work saved on this device.': 'تم حفظ العمل على هذا الجهاز.',
  'AdHoc details saved on this device.':
      'تم حفظ تفاصيل العملية المخصصة على هذا الجهاز.',
  'Edit flight details': 'تعديل تفاصيل الرحلة',
  'Arrival': 'الوصول',
  'Departure': 'المغادرة',
  'Actual arrival': 'الوصول الفعلي',
  'Choose the actual arrival time.': 'اختر وقت الوصول الفعلي.',
  'Select an aircraft type.': 'اختر نوع الطائرة.',
  'Enter the aircraft tail number.': 'أدخل رقم تسجيل الطائرة.',
  'Actual departure': 'المغادرة الفعلية',
  'Record actual arrival': 'تسجيل الوصول الفعلي',
  'Record actual departure': 'تسجيل المغادرة الفعلية',
  'Update arrival details': 'تحديث تفاصيل الوصول',
  'Update departure details': 'تحديث تفاصيل المغادرة',
  'Work package number': 'رقم حزمة العمل',
  'Customer signature': 'توقيع العميل',
  'Signature recorded': 'تم تسجيل التوقيع',
  'Loading saved signature': 'جارٍ تحميل التوقيع المحفوظ',
  'Saved signature preview unavailable': 'معاينة التوقيع المحفوظ غير متاحة',
  'Customer signature preview': 'معاينة توقيع العميل',
  'Optional': 'اختياري',
  'Services': 'الخدمات',
  'Service': 'الخدمة',
  'Service details': 'تفاصيل الخدمة',
  'Tasks': 'المهام',
  'Task': 'المهمة',
  'Task type': 'نوع المهمة',
  'Major': 'رئيسية',
  'Minor': 'فرعية',
  'Major task': 'مهمة رئيسية',
  'Minor task': 'مهمة فرعية',
  'Task details': 'تفاصيل المهمة',
  'ATA chapter': 'فصل ATA',
  'Tools': 'الأدوات',
  'Materials': 'المواد',
  'General support': 'الدعم العام',
  'Resource': 'المورد',
  'Resource details': 'تفاصيل المورد',
  'Quantity': 'الكمية',
  'Start': 'البدء',
  'End': 'الانتهاء',
  'Employee': 'الموظف',
  'Performed by': 'المنفذون',
  'Performer start': 'بداية عمل الموظف',
  'Performer end': 'نهاية عمل الموظف',
  'Performer remarks': 'ملاحظات الموظف',
  'Remove performer': 'إزالة الموظف',
  'No performers added': 'لم يُضف أي موظف',
  'Me': 'أنا',
  'Customer': 'العميل',
  'Customer reference': 'مرجع العميل',
  'Attachments': 'المرفقات',
  'Attachment': 'مرفق',
  'Attachment options': 'خيارات المرفق',
  'No attachments': 'لا توجد مرفقات',
  'Photo': 'صورة',
  'PDF document': 'مستند PDF',
  'Remove': 'إزالة',
  'Attachment limit reached': 'تم بلوغ الحد الأقصى للمرفقات',
  'This preview is unavailable.': 'لا تتوفر هذه المعاينة.',
  'Could not open that attachment. Check file and camera access, then try again.':
      'تعذر فتح المرفق. تحقق من الوصول إلى الملفات والكاميرا ثم أعد المحاولة.',
  'Add attachment': 'إضافة مرفق',
  'Add service': 'إضافة خدمة',
  'Add task': 'إضافة مهمة',
  'Add performer': 'إضافة موظف',
  'Add resource': 'إضافة مورد',
  'Add return to ramp': 'إضافة عودة إلى الساحة',
  'Choose a file': 'اختيار ملف',
  'Choose photo': 'اختيار صورة',
  'Take photo': 'التقاط صورة',
  'Cancellation time': 'وقت الإلغاء',
  'Cancellation details': 'تفاصيل الإلغاء',
  'Planned cancellation': 'إلغاء مخطط',
  'Planned': 'مخطط',
  'Unplanned': 'غير مخطط',
  'Revert cancellation?': 'هل تريد التراجع عن الإلغاء؟',
  'The app will confirm your saved cancellation before removing that exact report.':
      'سيتحقق التطبيق من الإلغاء المحفوظ قبل إزالة ذلك التقرير تحديدًا.',
  'Your saved cancellation report will be removed when this change syncs.':
      'سيُزال تقرير الإلغاء الخاص بك عند مزامنة هذا التغيير.',
  'Revert': 'تراجع عن الإلغاء',
  'Save reversion': 'حفظ التراجع عن الإلغاء',
  'Revert the recorded cancellation?': 'هل تريد التراجع عن الإلغاء المسجّل؟',
  'Review the recorded cancellation before removing it.':
      'راجع تقرير الإلغاء المسجّل قبل إزالته.',
  'The exact cancellation assigned to you will be removed on synchronization.':
      'سيُزال تقرير الإلغاء المحدد باسمك عند المزامنة.',
  'Clear the saved reversion?': 'هل تريد إزالة طلب التراجع المحفوظ؟',
  'Clear saved reversion': 'إزالة طلب التراجع المحفوظ',
  'Your cancellation is no longer recorded on the flight.':
      'لم يعد تقرير الإلغاء الخاص بك مسجّلًا على الرحلة.',
  'Saved reversion cleared.': 'تمت إزالة طلب التراجع المحفوظ.',
  'Reviewed reversion saved on this device.':
      'تم حفظ طلب التراجع بعد مراجعته على هذا الجهاز.',
  'Reversion saved on this device.':
      'تم حفظ طلب التراجع عن الإلغاء على هذا الجهاز.',
  'Reversion is saved on this device and will finish when it synchronizes.':
      'تم حفظ طلب التراجع عن الإلغاء على هذا الجهاز، وسيكتمل عند المزامنة.',
  'The current cancellation reports could not be verified.':
      'تعذّر التحقق من تقارير الإلغاء الحالية.',
  'The previously targeted cancellation is no longer recorded.':
      'لم يعد تقرير الإلغاء الذي اخترته سابقًا مسجّلًا.',
  'Your current flight permissions do not allow a cancellation change.':
      'صلاحياتك الحالية على الرحلة لا تسمح بتغيير الإلغاء.',
  'Resolve your saved cancellation before opening work.':
      'عالج الإلغاء المحفوظ قبل فتح أعمال الرحلة.',
  'Could not save the cancellation change.': 'تعذّر حفظ تغيير الإلغاء.',
  'The saved flight is unavailable. Its local input is still in Sync Hub.': 'الرحلة المحفوظة غير متاحة. لا تزال بياناتها المحفوظة على الجهاز في مركز المزامنة.',
  'Connect to refresh this flight before reviewing the saved change.':
      'اتصل بالشبكة لتحديث الرحلة قبل مراجعة التغيير المحفوظ.',
  'Remarks (include name and email)':
      'الملاحظات (أدخل الاسم والبريد الإلكتروني)',
  'Choose the cancellation time.': 'اختر وقت الإلغاء.',
  'Scheduled arrival': 'الوصول المجدول',
  'Scheduled departure': 'المغادرة المجدولة',
  'Is flight': 'رحلة جوية',
  'Flight details': 'تفاصيل الرحلة',
  'A flight number and schedule are required.':
      'رقم الرحلة والموعد المجدول مطلوبان.',
  'A customer is required. The flight number and schedule are optional.':
      'العميل مطلوب. رقم الرحلة والموعد المجدول اختياريان.',
  'Select date and time': 'اختر التاريخ والوقت',
  'Station date': 'تاريخ المحطة',
  'Station time': 'توقيت المحطة',
  'Enter an hour from 0 to 23.': 'أدخل ساعة من ٠ إلى ٢٣.',
  'Enter a minute from 0 to 59.': 'أدخل دقيقة من ٠ إلى ٥٩.',
  'Not recorded': 'لم يُسجَّل',
  'No selection': 'لا يوجد خيار محدد',
  'Search': 'بحث',
  'Jump to section': 'انتقل إلى قسم',
  'No options available': 'لا توجد خيارات متاحة',
  'No matching options': 'لا توجد خيارات مطابقة',
  'Loading options': 'جارٍ تحميل الخيارات',
  'Could not load options': 'تعذر تحميل الخيارات',
  'Choose an option': 'اختر خيارًا',
  'Recorded selection': 'الخيار المسجل',
  'Showing downloaded options.': 'تُعرض الخيارات التي تم تنزيلها.',
  'This station time is skipped or repeated because of a clock change. Choose another time.':
      'هذا التوقيت غير موجود أو مكرر بسبب تغيير الساعة. اختر توقيتًا آخر.',
  'No arrival recorded': 'لم يُسجَّل الوصول',
  'No departure recorded': 'لم تُسجَّل المغادرة',
  'No returns recorded': 'لم تُسجَّل عودة إلى الساحة',
  'No services recorded': 'لم تُسجَّل خدمات',
  'No tasks recorded': 'لم تُسجَّل مهام',
  'Recorded resource': 'مورد مسجل',
  'No resources recorded': 'لم تُسجَّل موارد',
  'Choose a resource.': 'اختر موردًا.',
  'Describe the unknown resource in Remarks.':
      'صِف المورد غير المعروف في الملاحظات.',
  'Remarks must be 2,000 characters or fewer.':
      'يجب ألا تتجاوز الملاحظات ٢٬٠٠٠ حرف.',
  'Enter a positive quantity with at most two decimal places.':
      'أدخل كمية موجبة بمنزلتين عشريتين على الأكثر.',
  'Quantity resources do not use start or end times.':
      'الموارد المحسوبة بالكمية لا تتطلب وقت بدء أو انتهاء.',
  'Choose the resource start time.': 'اختر وقت بدء استخدام المورد.',
  'Close each duration resource.': 'سجّل انتهاء كل مورد محسوب بالمدة.',
  'Keep the resource period within the work period.':
      'يجب أن تقع مدة استخدام المورد ضمن مدة العمل.',
  'Choose the start time.': 'اختر وقت البدء.',
  'Start must be within the actual arrival and departure.':
      'يجب أن يقع وقت البدء بين الوصول الفعلي والمغادرة الفعلية.',
  'End must be after Start and within the actual departure.':
      'يجب أن يكون الانتهاء بعد البدء وقبل المغادرة الفعلية أو عندها.',
  'Close this work before departure.': 'أنه هذا العمل قبل المغادرة.',
  'Choose an allowed service.': 'اختر خدمة مسموحًا بها.',
  'Describe the unknown service in Remarks.':
      'صِف الخدمة غير المعروفة في الملاحظات.',
  'Choose Major or Minor.': 'اختر مهمة رئيسية أو فرعية.',
  'Check the length of the reference and remarks.':
      'تحقّق من طول المرجع والملاحظات.',
  'Choose at least one performer.': 'اختر موظفًا منفذًا واحدًا على الأقل.',
  'Choose an employee and start time for every performer.':
      'اختر موظفًا ووقت بدء لكل منفذ.',
  'Performer remarks must be 2,000 characters or fewer.':
      'يجب ألا تتجاوز ملاحظات الموظف ٢٬٠٠٠ حرف.',
  'Close every performer period before closing this work.':
      'سجّل انتهاء مدة كل موظف قبل إنهاء هذا العمل.',
  'Close staff periods first': 'أغلق فترات الموظفين أولاً',
  'Close resource periods first': 'أغلق فترات الموارد أولاً',
  'Close staff and resource periods first':
      'أغلق فترات الموظفين والموارد أولاً',
  'End is read-only for this record.': 'وقت الانتهاء للقراءة فقط في هذا السجل.',
  'Keep performer times within this work period.':
      'يجب أن تقع أوقات عمل الموظفين ضمن مدة هذا العمل.',
  'Times for the same performer cannot overlap.':
      'لا يمكن أن تتداخل فترات عمل الموظف نفسه.',
  'Attach at most ten files.': 'أرفق عشرة ملفات على الأكثر.',
  'New files must total 25 MB or less for this work item.':
      'يجب ألا يتجاوز إجمالي الملفات الجديدة لهذا العمل ٢٥ ميغابايت.',
  'Use each resource once.': 'استخدم كل مورد مرة واحدة.',
  'Enter Arrival Remarks for the Unknown customer.':
      'أدخل ملاحظات الوصول للعميل غير المعروف.',
  'Choose the return-to-ramp arrival.':
      'اختر وقت الوصول عند العودة إلى الساحة.',
  'Record valid arrival details and choose the actual departure time.':
      'سجّل تفاصيل وصول صالحة واختر وقت المغادرة الفعلي.',
  'Departure cannot be before arrival.': 'لا يمكن أن تسبق المغادرة الوصول.',
  'Record arrival before starting services or tasks.':
      'سجّل الوصول قبل بدء الخدمات أو المهام.',
  'Occurrences of the same service cannot overlap.':
      'لا يمكن أن تتداخل فترات الخدمة نفسها.',
  'Finish at least one service or task before departure from this return to ramp.':
      'أنه خدمة أو مهمة واحدة على الأقل قبل المغادرة من هذه العودة إلى الساحة.',
  'Arrival must follow all earlier returns to ramp.':
      'يجب أن يأتي الوصول بعد جميع حالات العودة السابقة إلى الساحة.',
  'Arrival must follow the flight’s departure.':
      'يجب أن يأتي الوصول بعد مغادرة الرحلة.',
  'Departure must precede the next return to ramp.':
      'يجب أن تسبق المغادرة العودة التالية إلى الساحة.',
  'Start needed': 'وقت البدء مطلوب',
  'Start entered': 'تم إدخال وقت البدء',
  'Start and end entered': 'تم إدخال وقتَي البدء والانتهاء',
  'Not started': 'لم يبدأ',
  'Active': 'نشط',
  'Completed': 'مكتمل',
  '{count} active': '{count} قيد العمل',
  '{count} completed': '{count} مكتمل',
  'Go to active work': 'انتقل إلى العمل الجاري',
  'Go to completed work': 'انتقل إلى العمل المكتمل',
  'Open': 'مفتوح',
  'Closed': 'مغلق',
  'Arrival unavailable': 'وقت الوصول غير متاح',
  'Remove unsaved arrival': 'إزالة الوصول غير المحفوظ',
  'Remove unsaved departure': 'إزالة المغادرة غير المحفوظة',
  'Remove new signature': 'إزالة التوقيع الجديد',
  'Remove task': 'إزالة المهمة',
  'Remove service': 'إزالة الخدمة',
  'Complete task': 'إكمال المهمة',
  'Complete service': 'إكمال الخدمة',
  'Choose an end time to complete this work.':
      'اختر وقت الانتهاء لإكمال هذا العمل.',
  'Only the work end and open performer or resource ends can be changed.':
      'يمكن تغيير نهاية العمل وأوقات انتهاء الموظفين أو الموارد المفتوحة فقط.',
  'Record valid arrival details first': 'سجّل تفاصيل الوصول أولًا',
  'Undo': 'تراجع',
  'Redo': 'إعادة',
  'Clear': 'مسح',
  'Replace signature': 'استبدال التوقيع',
  'Save signature': 'حفظ التوقيع',
  'Preparing signature': 'جارٍ تجهيز التوقيع',
  'Sign inside the box.': 'وقّع داخل المربع.',
  'Signature drawing area': 'منطقة رسم التوقيع',
  'Recorded customer signature': 'توقيع العميل المسجل',
  'The signature could not be saved.': 'تعذر حفظ التوقيع.',
  'This image could not be opened.': 'تعذر فتح هذه الصورة.',
  'Record voice note': 'تسجيل ملاحظة صوتية',
  'Voice note': 'ملاحظة صوتية',
  'Recording duration': 'مدة التسجيل',
  'Ready to record': 'جاهز للتسجيل',
  'Recording': 'جارٍ التسجيل',
  'Preparing recording': 'جارٍ تجهيز التسجيل',
  'Ready to attach': 'جاهز للإرفاق',
  'Use recording': 'استخدام التسجيل',
  'Listen': 'استماع',
  'Start recording': 'بدء التسجيل',
  'Stop recording': 'إيقاف التسجيل',
  'Record again': 'إعادة التسجيل',
  'Play voice note': 'تشغيل الملاحظة الصوتية',
  'Pause playback': 'إيقاف التشغيل مؤقتًا',
  'Resume playback': 'استئناف التشغيل',
  'Playing': 'جارٍ التشغيل',
  'Paused': 'متوقف مؤقتًا',
  'Playback position': 'موضع التشغيل',
  'Could not seek in this voice note.':
      'تعذر تغيير موضع التشغيل في هذه الملاحظة الصوتية.',
  'Ready to play': 'جاهز للتشغيل',
  'Microphone access is required. Allow it in device settings, then try again.':
      'يلزم الوصول إلى الميكروفون. اسمح به في إعدادات الجهاز ثم أعد المحاولة.',
  'The microphone could not start. Check device access and try again.':
      'تعذر تشغيل الميكروفون. تحقق من الوصول في الجهاز ثم أعد المحاولة.',
  'No voice note was recorded.': 'لم تُسجَّل ملاحظة صوتية.',
  'The voice note is empty or exceeds 25 MB.':
      'الملاحظة الصوتية فارغة أو تتجاوز 25 ميغابايت.',
  'Could not read the recording. Try again.':
      'تعذرت قراءة التسجيل. أعد المحاولة.',
  'This voice note could not be played.': 'تعذر تشغيل هذه الملاحظة الصوتية.',
  'Saved on this device': 'محفوظ على هذا الجهاز',
  'Waiting for earlier work to sync': 'بانتظار مزامنة العمل السابق',
  'Saved work changed. Reopen the flight before adding a return to ramp.':
      'تغيّر العمل المحفوظ. أعد فتح الرحلة قبل إضافة عودة إلى الساحة.',
  'Earlier flight work changed. Reopen this return before saving.':
      'تغيّر العمل السابق للرحلة. أعد فتح هذه العودة قبل الحفظ.',
  'Saved on this device · awaiting sync':
      'محفوظ على هذا الجهاز · بانتظار المزامنة',
  'Review the saved work in Sync Hub.': 'راجع العمل المحفوظ في مركز المزامنة.',
  'Needs review': 'بحاجة إلى مراجعة',
  'Draft on this device': 'مسودة على هذا الجهاز',
};

bool useAppleWorkWidgets(BuildContext context) =>
    Theme.of(context).platform == TargetPlatform.iOS;

Future<T?> openWorkPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(
      useAppleWorkWidgets(context)
          ? CupertinoPageRoute<T>(builder: (_) => page)
          : MaterialPageRoute<T>(builder: (_) => page),
    );

Future<bool> confirmWorkAction(
  BuildContext context,
  String title,
  String message, {
  required String action,
  bool destructive = false,
  bool useRootNavigator = true,
  bool waitForDismissal = false,
}) async {
  ModalRoute<bool>? dialogRoute;
  final result = await showAdaptiveDialog<bool>(
    context: context,
    useRootNavigator: useRootNavigator,
    builder: (dialogContext) {
      if (waitForDismissal) dialogRoute = ModalRoute.of<bool>(dialogContext);
      void finish(bool result) => Navigator.pop(dialogContext, result);
      if (useAppleWorkWidgets(context)) {
        return CupertinoAlertDialog(
          title: Text(workLabel(dialogContext, title)),
          content: Text(workLabel(dialogContext, message)),
          actions: [
            CupertinoDialogAction(
              onPressed: () => finish(false),
              child: Text(workLabel(dialogContext, 'Keep editing')),
            ),
            CupertinoDialogAction(
              isDestructiveAction: destructive,
              onPressed: () => finish(true),
              child: Text(workLabel(dialogContext, action)),
            ),
          ],
        );
      }
      return AlertDialog(
        title: Text(workLabel(dialogContext, title)),
        content: Text(workLabel(dialogContext, message)),
        actions: [
          TextButton(
            onPressed: () => finish(false),
            child: Text(workLabel(dialogContext, 'Keep editing')),
          ),
          FilledButton(
            onPressed: () => finish(true),
            child: Text(workLabel(dialogContext, action)),
          ),
        ],
      );
    },
  );
  if (dialogRoute case final route?) await route.completed;
  return result ?? false;
}

class WorkFormScaffold extends StatelessWidget {
  const WorkFormScaffold({
    super.key,
    required this.title,
    required this.body,
    required this.onSubmit,
    this.busy = false,
    this.busyLabel,
    this.submitLabel = 'Save',
  });

  final String title;
  final Widget body;
  final VoidCallback? onSubmit;
  final bool busy;
  final String? busyLabel;
  final String submitLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final apple = useAppleWorkWidgets(context);
    final submit = workLabel(
      context,
      busy ? (busyLabel ?? 'Saving on this device') : submitLabel,
    );
    final action = busy ? null : onSubmit;
    return Scaffold(
      backgroundColor: colors.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        centerTitle: apple,
        title: Text(
          workLabel(context, title),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: colors.outlineVariant),
        ),
        actions: apple
            ? [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: busy
                      ? SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator.adaptive(
                                semanticsLabel: submit,
                              ),
                            ),
                          ),
                        )
                      : TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: action,
                          child: Text(submit),
                        ),
                ),
              ]
            : null,
      ),
      bottomNavigationBar: apple
          ? null
          : Material(
              color: colors.surface,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: colors.outlineVariant)),
                ),
                child: SafeArea(
                  top: false,
                  child: _WorkBodyWidth(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                        ),
                        onPressed: action,
                        child: Semantics(liveRegion: busy, child: Text(submit)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
      body: body,
    );
  }
}

class _WorkBodyWidth extends StatelessWidget {
  const _WorkBodyWidth({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final gutter = constraints.maxWidth < 360 ? 12.0 : 20.0;
      final inset = math.max(gutter, (constraints.maxWidth - 640) / 2);
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: inset),
        child: child,
      );
    },
  );
}

class WorkFormBody extends StatelessWidget {
  const WorkFormBody({
    super.key,
    required this.children,
    this.error,
    this.controller,
    this.keepFieldsMounted = false,
  });
  final List<Widget> children;
  final String? error;
  final ScrollController? controller;
  final bool keepFieldsMounted;

  @override
  Widget build(BuildContext context) {
    final padding = EdgeInsets.only(top: error == null ? 16 : 0, bottom: 14);
    const keyboardDismissBehavior = ScrollViewKeyboardDismissBehavior.onDrag;
    return SafeArea(
      top: false,
      child: _WorkBodyWidth(
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (error case final message?)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * .42,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(top: 12),
                    child: WorkNotice(message, error: true),
                  ),
                ),
              Expanded(
                child: ListView(
                  controller: controller,
                  padding: padding,
                  keyboardDismissBehavior: keyboardDismissBehavior,
                  addSemanticIndexes: !keepFieldsMounted,
                  semanticChildCount: keepFieldsMounted ? 0 : null,
                  children: keepFieldsMounted
                      ? [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: children,
                          ),
                        ]
                      : children,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class WorkFlightOverview extends StatelessWidget {
  const WorkFlightOverview({
    super.key,
    required this.flight,
    required this.station,
    this.localStatus,
    this.returnSequence,
    this.workActions = const [],
  });

  final WorkJson flight;
  final tz.Location station;
  final String? localStatus;
  final int? returnSequence;
  final List<Widget> workActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final flightNumber = workText(flight['flightNumber']);
    final customer = workText(flight['customerName']);
    final stationCode = workText(flight['stationIata']);
    final metadata = [
      ?stationCode,
      if (flightNumber != null && customer != null) customer,
      if (returnSequence case final sequence?)
        '${workLabel(context, 'Return')} ${MaterialLocalizations.of(context).formatDecimal(sequence)}',
    ];
    final arrival = formatWorkTime(
      context,
      station,
      flight['scheduledArrivalUtc'],
    );
    final departure = formatWorkTime(
      context,
      station,
      flight['scheduledDepartureUtc'],
    );
    final statusColor = switch (localStatus) {
      savedWorkNeedsReview || savedWorkSyncFailed => colors.error,
      _ => colors.tertiary,
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 24),
      elevation: 0,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SizedBox.square(
                    dimension: 48,
                    child: Icon(
                      flight['isFlight'] == false
                          ? Icons.assignment_outlined
                          : Icons.flight_outlined,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          flightNumber ??
                              customer ??
                              workLabel(context, 'Work order'),
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      if (metadata.isNotEmpty)
                        Text(
                          metadata.join(' · '),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (arrival != null || departure != null) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 18,
                runSpacing: 8,
                children: [
                  if (arrival != null) _WorkOverviewTime('STA', arrival),
                  if (departure != null) _WorkOverviewTime('STD', departure),
                ],
              ),
            ],
            if (localStatus case final status?) ...[
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    switch (status) {
                      savedWorkNeedsReview => Icons.error_outline_rounded,
                      savedWorkSyncFailed => Icons.sync_problem_outlined,
                      _ => Icons.cloud_upload_outlined,
                    },
                    size: 18,
                    color: statusColor,
                  ),
                  Text(
                    workLabel(context, status),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: statusColor,
                    ),
                  ),
                ],
              ),
            ],
            if (workActions.isNotEmpty) ...[
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: workActions),
            ],
          ],
        ),
      ),
    );
  }
}

class _WorkOverviewTime extends StatelessWidget {
  const _WorkOverviewTime(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          workLabel(context, label),
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class WorkActionRow extends StatelessWidget {
  const WorkActionRow(
    this.label, {
    super.key,
    required this.onTap,
    this.reason,
    this.icon = Icons.add,
  });

  final String label;
  final VoidCallback? onTap;
  final String? reason;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ListTile(
      minTileHeight: 54,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
      leading: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        child: SizedBox.square(
          dimension: 36,
          child: Icon(
            icon,
            size: 20,
            color: onTap == null ? colors.onSurfaceVariant : colors.onSurface,
          ),
        ),
      ),
      title: Text(
        workLabel(context, label),
        style: theme.textTheme.bodyLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: onTap == null ? colors.onSurfaceVariant : colors.onSurface,
        ),
      ),
      subtitle: reason == null ? null : Text(workLabel(context, reason!)),
      enabled: onTap != null,
      onTap: onTap,
    );
  }
}

class WorkSection extends StatelessWidget {
  const WorkSection(this.heading, {super.key, required this.children});
  final String heading;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(0, 0, 0, 8),
            child: Semantics(
              header: true,
              child: Text(
                workLabel(context, heading),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            color: colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colors.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < children.length; index++) ...[
                  if (index != 0)
                    const Divider(height: 1, indent: 16, endIndent: 16),
                  children[index],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class WorkNotice extends StatelessWidget {
  const WorkNotice(this.message, {super.key, this.error = false});
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: error ? colors.errorContainer : colors.surfaceContainerLow,
          border: Border.all(
            color: error ? colors.error : colors.outlineVariant,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              error ? Icons.error_outline_rounded : Icons.info_outline_rounded,
              size: 20,
              color: error ? colors.onErrorContainer : colors.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                workLabel(context, message),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: error ? colors.onErrorContainer : colors.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WorkTextRow extends StatelessWidget {
  const WorkTextRow({
    super.key,
    required this.label,
    this.value,
    required this.onChanged,
    this.maxLength,
    this.multiline = false,
    this.uppercase = false,
    this.number = false,
    this.error,
  });

  final String label;
  final Object? value;
  final ValueChanged<String?>? onChanged;
  final int? maxLength;
  final bool multiline;
  final bool uppercase;
  final bool number;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fieldLabel = workLabel(context, label);
    final editable = onChanged != null;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(9),
      borderSide: BorderSide(color: colors.outlineVariant),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(
            child: Text(
              fieldLabel,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: fieldLabel,
            child: TextFormField(
              initialValue: workText(value),
              enabled: editable,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: colors.onSurface,
              ),
              keyboardType: multiline
                  ? TextInputType.multiline
                  : number
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : TextInputType.text,
              textInputAction: multiline
                  ? TextInputAction.newline
                  : TextInputAction.next,
              textCapitalization: uppercase
                  ? TextCapitalization.characters
                  : multiline
                  ? TextCapitalization.sentences
                  : TextCapitalization.none,
              maxLength: maxLength,
              maxLines: multiline ? 4 : 1,
              minLines: multiline ? 2 : 1,
              onTapOutside: (_) =>
                  FocusManager.instance.primaryFocus?.unfocus(),
              onChanged: onChanged == null
                  ? null
                  : (value) => onChanged!(workText(value)),
              decoration: InputDecoration(
                constraints: BoxConstraints(minHeight: editable ? 48 : 0),
                contentPadding: editable
                    ? const EdgeInsets.symmetric(horizontal: 12, vertical: 11)
                    : EdgeInsets.zero,
                hintText: editable ? null : workLabel(context, 'Not recorded'),
                hintStyle: theme.textTheme.bodyLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                filled: editable,
                fillColor: colors.surfaceContainerLowest,
                errorText: error == null ? null : workLabel(context, error!),
                errorMaxLines: 4,
                border: border,
                enabledBorder: border,
                disabledBorder: InputBorder.none,
                focusedBorder: border.copyWith(
                  borderSide: BorderSide(color: colors.primary, width: 2),
                ),
                counterText: '',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String? formatWorkTime(
  BuildContext context,
  tz.Location station,
  Object? value,
) {
  final time = workTime(value);
  if (time == null) return null;
  final local = tz.TZDateTime.from(time, station);
  final labels = MaterialLocalizations.of(context);
  return '${labels.formatMediumDate(local)} · ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}';
}

class WorkDateRow extends StatelessWidget {
  const WorkDateRow({
    super.key,
    required this.label,
    required this.station,
    this.value,
    this.seed,
    this.seedAtOpen,
    this.onChanged,
    this.error,
    this.unavailableMessage,
  });

  final String label;
  final tz.Location station;
  final Object? value;
  final Object? seed;
  final DateTime Function()? seedAtOpen;
  final ValueChanged<String?>? onChanged;
  final String? error;
  final String? unavailableMessage;

  @override
  Widget build(BuildContext context) {
    final string = formatWorkTime(context, station, value);
    return _WorkSelectionRow(
      label: label,
      error: error,
      value: string,
      placeholder: onChanged == null
          ? unavailableMessage ?? 'Not recorded'
          : 'Select date and time',
      icon: Icons.schedule_outlined,
      trailing: onChanged == null || string == null
          ? null
          : IconButton(
              icon: const Icon(Icons.clear, size: 20),
              tooltip:
                  '${workLabel(context, 'Clear')} ${workLabel(context, label)}',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => onChanged!(null),
            ),
      onTap: onChanged == null
          ? null
          : () async {
              // A clock-derived seed is an exact instant, even during the
              // repeated hour at the station.
              final original = workTime(value) ?? seedAtOpen?.call();
              final instant = await pickWorkStationTime(
                context,
                station,
                original,
                workTime(seed),
              );
              if (instant != null && context.mounted) onChanged!(instant);
            },
    );
  }
}

class _WorkSelectionRow extends StatelessWidget {
  const _WorkSelectionRow({
    required this.label,
    required this.value,
    required this.placeholder,
    required this.onTap,
    this.icon,
    this.trailing,
    this.error,
  });

  final String label;
  final String? value;
  final String placeholder;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selection = Text(
      value ?? workLabel(context, placeholder),
      style: theme.textTheme.bodyLarge?.copyWith(
        color: value == null ? colors.onSurfaceVariant : colors.onSurface,
      ),
    );
    return ListTile(
      minTileHeight: 58,
      contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 4, 12, 4),
      leading: icon == null
          ? null
          : Icon(icon, size: 20, color: colors.onSurfaceVariant),
      title: Text(
        workLabel(context, label),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: error == null
          ? selection
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                selection,
                Semantics(
                  liveRegion: true,
                  child: Text(
                    workLabel(context, error!),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.error,
                    ),
                  ),
                ),
              ],
            ),
      trailing:
          trailing ??
          (onTap == null
              ? null
              : Icon(Icons.chevron_right, color: colors.onSurfaceVariant)),
      onTap: onTap,
    );
  }
}

Future<String?> pickWorkStationTime(
  BuildContext context,
  tz.Location station,
  DateTime? original,
  DateTime? seed,
) async {
  final local = tz.TZDateTime.from(original ?? seed ?? DateTime.now(), station);
  final viewport = MediaQuery.sizeOf(context);
  final typeScale = MediaQuery.textScalerOf(context).scale(17) / 17;
  // The combined wheel needs room for the localized date and both time columns.
  final compactPicker =
      viewport.width < 310 * typeScale || viewport.height < 450;
  DateTime? wall;
  if (useAppleWorkWidgets(context) && !compactPicker) {
    final initial = DateTime.utc(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
    );
    var selected = initial;
    wall = await showCupertinoModalPopup<DateTime>(
      context: context,
      useRootNavigator: false,
      builder: (sheet) => Material(
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  CupertinoButton(
                    onPressed: () => Navigator.pop(sheet),
                    minimumSize: const Size(48, 48),
                    child: Text(workLabel(sheet, 'Cancel')),
                  ),
                  Expanded(
                    child: Text(
                      workLabel(sheet, 'Station time'),
                      textAlign: TextAlign.center,
                      style: Theme.of(sheet).textTheme.titleSmall,
                    ),
                  ),
                  CupertinoButton(
                    onPressed: () => Navigator.pop(sheet, selected),
                    minimumSize: const Size(48, 48),
                    child: Text(workLabel(sheet, 'Done')),
                  ),
                ],
              ),
              Semantics(
                label: '${workLabel(sheet, 'Station time')} · ${station.name}',
                child: SizedBox(
                  height: math.min(236, MediaQuery.sizeOf(sheet).height * .48),
                  child: CupertinoDatePicker(
                    mode: CupertinoDatePickerMode.dateAndTime,
                    use24hFormat: true,
                    initialDateTime: initial,
                    onDateTimeChanged: (value) => selected = value,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  } else {
    final date = await showDatePicker(
      context: context,
      useRootNavigator: false,
      helpText: workLabel(context, 'Station date'),
      initialEntryMode: compactPicker
          ? DatePickerEntryMode.inputOnly
          : DatePickerEntryMode.calendar,
      initialDate: DateTime(local.year, local.month, local.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (date == null || !context.mounted) return null;
    final initialTime = TimeOfDay.fromDateTime(local);
    final time = compactPicker
        ? await _pickCompactStationTime(context, initialTime)
        : await showTimePicker(
            context: context,
            useRootNavigator: false,
            helpText: workLabel(context, 'Station time'),
            initialTime: initialTime,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(alwaysUse24HourFormat: true),
              child: child!,
            ),
          );
    if (time == null) return null;
    wall = DateTime.utc(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
  }
  if (wall == null || !context.mounted) return null;
  final instant = stationTimeToUtc(station, wall, original: original);
  if (instant == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          workLabel(
            context,
            'This station time is skipped or repeated because of a clock change. Choose another time.',
          ),
        ),
      ),
    );
  }
  return instant?.toIso8601String();
}

Future<TimeOfDay?> _pickCompactStationTime(
  BuildContext context,
  TimeOfDay initial,
) {
  final form = GlobalKey<FormState>();
  var hour = initial.hour;
  var minute = initial.minute;

  int? number(String? value) => int.tryParse(
    String.fromCharCodes(
      (value ?? '').trim().runes.map(
        (rune) => switch (rune) {
          >= 0x0660 && <= 0x0669 => rune - 0x0660 + 0x30,
          >= 0x06f0 && <= 0x06f9 => rune - 0x06f0 + 0x30,
          _ => rune,
        },
      ),
    ),
    radix: 10,
  );

  return showDialog<TimeOfDay>(
    context: context,
    useRootNavigator: false,
    builder: (sheet) {
      final labels = MaterialLocalizations.of(sheet);
      Widget field(
        String label,
        int initialValue,
        int max,
        String error,
        ValueChanged<int> save,
      ) => TextFormField(
        initialValue: labels.formatDecimal(initialValue),
        decoration: InputDecoration(labelText: label, errorMaxLines: 3),
        keyboardType: TextInputType.number,
        validator: (input) {
          final value = number(input);
          return value == null || value < 0 || value > max
              ? workLabel(sheet, error)
              : null;
        },
        onSaved: (input) => save(number(input)!),
      );

      return AlertDialog(
        scrollable: true,
        title: Text(workLabel(sheet, 'Station time')),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 14,
            children: [
              field(
                labels.timePickerHourLabel,
                initial.hour,
                23,
                'Enter an hour from 0 to 23.',
                (value) => hour = value,
              ),
              field(
                labels.timePickerMinuteLabel,
                initial.minute,
                59,
                'Enter a minute from 0 to 59.',
                (value) => minute = value,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(sheet),
            child: Text(workLabel(sheet, 'Cancel')),
          ),
          TextButton(
            onPressed: () {
              final fields = form.currentState!;
              if (!fields.validate()) return;
              fields.save();
              Navigator.pop(sheet, TimeOfDay(hour: hour, minute: minute));
            },
            child: Text(workLabel(sheet, 'Done')),
          ),
        ],
      );
    },
  );
}

class WorkCatalogs {
  WorkCatalogs(this.api, this.stationId);
  final OperationsApi api;
  final String? stationId;

  Future<List<WorkJson>> options(
    String catalog, {
    ValueChanged<List<WorkJson>>? onVisible,
  }) async {
    final key = SharedCatalog.values.firstWhere(
      (value) => value.key == catalog,
    );
    final client = Catalogs(api);
    final scope = stationId;
    Future<List<WorkJson>> read() => key != SharedCatalog.staff
        ? client.options(key)
        : scope == null
        ? Future.value(<WorkJson>[])
        : client.stationStaff(scope);

    var revision = 0;
    void publish() {
      final current = ++revision;
      unawaited(() async {
        try {
          final visible = await read();
          if (current == revision) onVisible?.call(visible);
        } on OperationsException {
          // The picker ignores refresh callbacks after this session closes.
        }
      }());
    }

    try {
      client.addListener(publish);
      publish();
      await client.refresh(key);
      final choices = await read();
      final status = client.statuses[key];
      if (choices.isEmpty && status?.error != null) {
        throw OperationsException(
          status!.error!,
          statusCode: status.denied ? 403 : null,
        );
      }
      return choices;
    } finally {
      revision++;
      client.dispose();
    }
  }
}

class WorkOptionRow extends StatelessWidget {
  const WorkOptionRow({
    super.key,
    required this.label,
    required this.catalog,
    required this.catalogs,
    required this.selected,
    required this.onChanged,
    this.allowedIds,
    this.currentName,
    this.recordedAircraft,
    this.optional = false,
    this.error,
  });

  final String label;
  final String catalog;
  final WorkCatalogs catalogs;
  final Object? selected;
  final ValueChanged<WorkJson?>? onChanged;
  final Set<String>? allowedIds;
  final String? currentName;
  final ({String id, String model})? recordedAircraft;
  final bool optional;
  final String? error;

  static String titleFor(String catalog, WorkJson row) => switch (catalog) {
    'aircraft-types' =>
      '${row['manufacturer'] ?? ''} ${row['model'] ?? ''}'.trim(),
    'staff-members' => workText(row['fullName']) ?? 'Employee',
    'ata-chapters' => '${row['code'] ?? ''} ${row['title'] ?? ''}'.trim(),
    _ => workText(row['name']) ?? 'Unnamed',
  };

  @override
  Widget build(BuildContext context) => _WorkSelectionRow(
    label: label,
    error: error,
    value:
        currentName ??
        (selected == null ? null : workLabel(context, 'Recorded selection')),
    placeholder: onChanged == null ? 'No selection' : 'Choose an option',
    trailing: onChanged == null
        ? null
        : (optional && selected != null
              ? IconButton(
                  onPressed: () => onChanged!(null),
                  icon: const Icon(Icons.clear, size: 20),
                  tooltip:
                      '${workLabel(context, 'Clear')} ${workLabel(context, label)}',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                )
              : null),
    onTap: onChanged == null
        ? null
        : () async {
            final choice = await openWorkPage<WorkJson>(
              context,
              _WorkCatalogPage(this),
            );
            if (choice != null && context.mounted) onChanged!(choice);
          },
  );
}

class _WorkCatalogPage extends StatefulWidget {
  const _WorkCatalogPage(this.row);
  final WorkOptionRow row;

  @override
  State<_WorkCatalogPage> createState() => _WorkCatalogPageState();
}

class _WorkCatalogPageState extends State<_WorkCatalogPage> {
  final _scroll = ScrollController();
  final _groupAnchors = <String, GlobalKey>{};
  late final WorkJson? _recordedAircraft = switch ((
    widget.row.catalog,
    widget.row.recordedAircraft,
  )) {
    ('aircraft-types', final aircraft?) => {
      'id': aircraft.id,
      'model': aircraft.model,
    },
    _ => null,
  };
  int _jumpRevision = 0;
  List<WorkJson> available = [];
  String search = '';
  String? failure;
  bool loading = true;
  int request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void filter(String input) {
    final query = input.trim().toLowerCase();
    if (query == search) return;
    _jumpRevision++;
    setState(() => search = query);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> load() async {
    final revision = ++request;
    setState(() {
      loading = true;
      failure = null;
    });
    try {
      final rows = await widget.row.catalogs.options(
        widget.row.catalog,
        onVisible: (cached) {
          if (mounted && request == revision) {
            setState(() => available = cached);
          }
        },
      );
      if (mounted && request == revision) setState(() => available = rows);
    } on OperationsException catch (error) {
      if (!mounted || request != revision) return;
      setState(() {
        if (const [401, 403].contains(error.statusCode)) available = [];
        failure = error.message;
      });
    } on Exception {
      if (mounted && request == revision) {
        setState(() => failure = 'Could not load options');
      }
    } finally {
      if (mounted && request == revision) setState(() => loading = false);
    }
  }

  String titleOf(WorkJson row) =>
      WorkOptionRow.titleFor(widget.row.catalog, row);

  List<WorkJson> get _choices {
    final recorded = _recordedAircraft;
    if (recorded == null ||
        loading ||
        failure != null ||
        !widget.row.catalogs.api.isActive) {
      return available;
    }
    final id = (recorded['id'] as String).toLowerCase();
    if (available.any((row) => workText(row['id'])?.toLowerCase() == id)) {
      return available;
    }
    return [...available, recorded];
  }

  String _group(WorkJson row) {
    if (identical(row, _recordedAircraft)) {
      return workLabel(context, 'Saved aircraft');
    }
    final key = switch (widget.row.catalog) {
      'aircraft-types' => workText(row['manufacturer']),
      'ata-chapters' => workText(row['categoryName']),
      _ => null,
    };
    if (key != null) return key;
    final title = titleOf(row);
    return title.isEmpty ? '#' : title.characters.first.toUpperCase();
  }

  Future<void> _jumpToGroup(String group) async {
    final anchor = _groupAnchors[group]?.currentContext;
    if (anchor == null) return;
    final revision = ++_jumpRevision;
    FocusManager.instance.primaryFocus?.unfocus();
    await Scrollable.ensureVisible(anchor);
    // A lazy group can refine its scroll extent when it enters the viewport.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || revision != _jumpRevision) return;
    final visibleAnchor = _groupAnchors[group]?.currentContext;
    if (visibleAnchor != null && visibleAnchor.mounted) {
      await Scrollable.ensureVisible(visibleAnchor);
    }
  }

  Future<void> _chooseSection(List<String> groups) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final title = workLabel(context, 'Jump to section');
    const menuKey = ValueKey('work-catalog-sections');
    final String? group;
    if (useAppleWorkWidgets(context)) {
      group = await showCupertinoModalPopup<String>(
        context: context,
        useRootNavigator: false,
        builder: (sheet) => CupertinoActionSheet(
          key: menuKey,
          title: Text(title),
          actions: [
            for (final name in groups)
              CupertinoActionSheetAction(
                onPressed: () => Navigator.pop(sheet, name),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Center(child: Text(name)),
                ),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.pop(sheet),
            child: Text(workLabel(sheet, 'Cancel')),
          ),
        ),
      );
    } else {
      group = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => FractionallySizedBox(
          heightFactor: .65,
          child: SafeArea(
            top: false,
            child: ListView.builder(
              key: menuKey,
              itemCount: groups.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return ListTile(
                    title: Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  );
                }
                final name = groups[index - 1];
                return ListTile(
                  minTileHeight: 48,
                  title: Text(name),
                  onTap: () => Navigator.pop(sheet, name),
                );
              },
            ),
          ),
        ),
      );
    }
    if (mounted && group != null) await _jumpToGroup(group);
  }

  Widget _groupList(Map<String, List<WorkJson>> groups) {
    final slivers = <Widget>[];
    final indexTargets = <String, String>{};
    var rowOffset = 0;
    for (final MapEntry(key: group, value: rows) in groups.entries) {
      indexTargets.putIfAbsent(_catalogInitial(group), () => group);
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            key: _groupAnchors.putIfAbsent(group, () => GlobalKey()),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 14, 12, 4),
            child: Semantics(
              header: true,
              child: Text(
                group,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      );
      slivers.add(
        SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, index) => _optionTile(context, rows[index]),
            childCount: rows.length,
            semanticIndexOffset: rowOffset,
          ),
        ),
      );
      rowOffset += rows.length;
    }
    slivers.add(const SliverPadding(padding: EdgeInsets.only(bottom: 16)));
    final letters = indexTargets.keys.toList();
    final indexHeight = math.max(48.0, letters.length * 18.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final showRail =
            letters.length > 1 &&
            constraints.maxWidth >= 280 &&
            constraints.maxHeight >= indexHeight &&
            MediaQuery.textScalerOf(context).scale(12) <= 16;
        return Row(
          children: [
            Expanded(
              child: CustomScrollView(
                key: const ValueKey('work-catalog-list'),
                controller: _scroll,
                semanticChildCount: rowOffset,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: slivers,
              ),
            ),
            if (showRail) ...[
              const SizedBox(width: 4),
              SectionIndex(
                hitTargetKey: const ValueKey('work-catalog-index'),
                letters: letters,
                height: indexHeight,
                onJump: (letter) =>
                    unawaited(_jumpToGroup(indexTargets[letter]!)),
              ),
            ],
          ],
        );
      },
    );
  }

  String? _staffRole(WorkJson row) => widget.row.catalog == 'staff-members'
      ? workText(row['manpowerTypeName'])
      : null;

  Widget _optionTile(BuildContext context, WorkJson row) {
    final colors = Theme.of(context).colorScheme;
    final metadata = [
      ?workText(row['employeeId'] ?? row['iataCode']),
      ?_staffRole(row),
    ];
    final selected = row['id'] == widget.row.selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          key: ValueKey('work-option:${row['id']}'),
          minTileHeight: 54,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          title: Text(titleOf(row)),
          subtitle: metadata.isEmpty ? null : Text(metadata.join(' · ')),
          selected: selected,
          selectedColor: colors.onSurface,
          selectedTileColor: colors.surfaceContainerHigh,
          trailing: selected
              ? Icon(Icons.check_rounded, color: colors.secondary)
              : null,
          onTap: () => Navigator.pop(context, row),
        ),
        const Divider(height: 1, indent: 12, endIndent: 12),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final apple = useAppleWorkWidgets(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final searchHint = workLabel(context, 'Search');
    const searchKey = ValueKey('work-catalog-search');
    final rows =
        _choices
            .where((row) => widget.row.allowedIds?.contains(row['id']) ?? true)
            .where(
              (row) => [
                titleOf(row),
                ?workText(
                  row['employeeId'] ?? row['iataCode'] ?? row['categoryName'],
                ),
                ?_staffRole(row),
                if (identical(row, _recordedAircraft)) _group(row),
              ].any((value) => value.toLowerCase().contains(search)),
            )
            .toList()
          ..sort((a, b) {
            final group = _group(a)
                .toLowerCase()
                .compareTo(_group(b).toLowerCase());
            return group != 0
                ? group
                : titleOf(a).toLowerCase().compareTo(titleOf(b).toLowerCase());
          });
    final groups = <String, List<WorkJson>>{};
    for (final row in rows) {
      (groups[_group(row)] ??= []).add(row);
    }
    _groupAnchors.removeWhere((group, _) => !groups.containsKey(group));
    return Scaffold(
      backgroundColor: colors.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        centerTitle: apple,
        title: Text(workLabel(context, widget.row.label)),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: colors.outlineVariant),
        ),
      ),
      body: SafeArea(
        top: false,
        child: _WorkBodyWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: apple
                          ? ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: CupertinoSearchTextField(
                                key: searchKey,
                                placeholder: searchHint,
                                onChanged: filter,
                              ),
                            )
                          : SearchBar(
                              key: searchKey,
                              hintText: searchHint,
                              leading: const Icon(Icons.search),
                              onChanged: filter,
                            ),
                    ),
                    if (groups.length > 1) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        key: const ValueKey('work-catalog-jump'),
                        tooltip: workLabel(context, 'Jump to section'),
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: const Icon(Icons.sort_by_alpha_rounded),
                        onPressed: () => _chooseSection(groups.keys.toList()),
                      ),
                    ],
                  ],
                ),
              ),
              if (loading && rows.isNotEmpty)
                LinearProgressIndicator(
                  minHeight: 2,
                  semanticsLabel: workLabel(context, 'Loading options'),
                ),
              if (!loading && failure != null && rows.isNotEmpty)
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          workLabel(context, 'Showing downloaded options.'),
                          style: theme.textTheme.bodyMedium,
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: load,
                          child: Text(workLabel(context, 'Retry')),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: groups.isEmpty ? _empty(context) : _groupList(groups),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    if (loading) {
      return Center(
        child: CircularProgressIndicator.adaptive(
          semanticsLabel: workLabel(context, 'Loading options'),
        ),
      );
    }
    final colors = Theme.of(context).colorScheme;
    final message = failure;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(12, 32, 12, 20),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message != null) ...[
              WorkNotice(message, error: true),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(88, 48),
                ),
                onPressed: load,
                child: Text(workLabel(context, 'Retry')),
              ),
            ] else ...[
              Icon(
                search.isEmpty ? Icons.list_alt_outlined : Icons.search_off,
                size: 28,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(height: 10),
              Text(
                workLabel(
                  context,
                  search.isEmpty
                      ? 'No options available'
                      : 'No matching options',
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final _catalogLeadingLetter = RegExp(r'^\p{L}', unicode: true);

String _catalogInitial(String section) {
  final title = section.trim();
  if (!_catalogLeadingLetter.hasMatch(title)) return '#';
  return title.characters.first.toUpperCase();
}

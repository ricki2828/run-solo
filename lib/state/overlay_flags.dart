/// Whether Run may send the runner's birth year and sex to their own server
/// for Health Age (decision B2, pending). While this is false:
/// - nothing about age or sex leaves the phone for the overlay,
/// - the "Health Age uses my birth year and sex" sub-switch is hidden,
/// - the Health Age tile shows the offset only ("-2.8 y vs your age").
///
/// The one place to flip it, once Ricki has answered.
const bool kOverlaySendsAgeSex = false;

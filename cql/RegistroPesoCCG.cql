library RegistroPesoCCG version '0.1.0'

using FHIR version '4.0.1'

context Patient

// Politica exclusivamente didactica, con fechas fijas para reproducibilidad.
define "EsAdulto":
  Coalesce((years between Patient.birthDate.value and @2025-01-01) >= 18, false)

define function "EnPeriodo"(fecha FHIR.dateTime):
  fecha.value during Interval[@2025-01-01T00:00:00.000, @2025-12-31T23:59:59.999]

define "TienePesoFinal":
  exists ([Observation] O
    where O.status.value = 'final'
      and exists (O.code.coding C
        where C.system.value = 'http://loinc.org' and C.code.value = '29463-7')
      and "EnPeriodo"(O.effective as FHIR.dateTime)
      and (O.value as FHIR.Quantity).value.value > 0
      and (O.value as FHIR.Quantity).system.value = 'http://unitsofmeasure.org'
      and (O.value as FHIR.Quantity).code.value = 'kg')

// En este piloto, el rechazo solo resuelve la CARD durante este encuentro.
define "RechazadaEnEncuentro":
  exists ([Task] T
    where T.status.value = 'rejected'
      and T.instantiatesUri.value = 'http://example.org/fhir/PlanDefinition/ccg-card-peso|0.1.0'
      and T.encounter.reference.value = 'Encounter/ccg-' + Patient.id.value)

define "RequiereCapturarPeso":
  "EsAdulto" and not "TienePesoFinal" and not "RechazadaEnEncuentro"

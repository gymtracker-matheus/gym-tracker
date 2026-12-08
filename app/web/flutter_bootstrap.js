{{flutter_js}}
{{flutter_build_config}}

// GYM TRACKER (R002-P01): nenhuma requisição externa. O Flutter buscaria fontes de reserva
// (símbolos e outros alfabetos) em fonts.gstatic.com; aqui elas só podem vir do próprio endereço.
// Sem esses arquivos, um símbolo raro sem cobertura nas fontes do app aparece como um quadrado.
_flutter.loader.load({
  config: { fontFallbackBaseUrl: "assets/gt-fontes-reserva/" },
});

# MlKitInitProvider discovers these registrars through manifest metadata and
# calls their no-argument constructors by reflection.
-keep class com.google.mlkit.** implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}

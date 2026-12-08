import QtQuick 2.15
import Lomiri.Components 1.3
import GSettings 1.0

MainView {
    id: mainView
    objectName: "a70PrivacyMainView"
    applicationName: "a70-privacy"
    width: units.gu(45)
    height: units.gu(75)
    theme.name: "Lomiri.Components.Themes.SuruDark"

    GSettings {
        id: privacySettings
        schema.id: "com.a70q.privacy"
    }

    Page {
        id: mainPage
        header: PageHeader {
            id: pageHeader
            title: "Privacy Switches"
        }

        Column {
            anchors {
                top: pageHeader.bottom
                left: parent.left
                right: parent.right
                margins: units.gu(2)
            }
            spacing: units.gu(2)

            Label {
                width: parent.width
                wrapMode: Text.WordWrap
                textSize: Label.Small
                color: theme.palette.normal.backgroundSecondaryText
                text: "Global hardware kill-switches synchronized with the Lomiri Quick Settings top panel."
            }

            // Microphone Card
            Rectangle {
                width: parent.width
                height: units.gu(11)
                radius: units.gu(1.2)
                color: privacySettings.micEnabled ? "#1B2E26" : "#381B1E"
                border.width: units.dp(1)
                border.color: privacySettings.micEnabled ? "#2E8B57" : "#D9534F"

                Row {
                    anchors {
                        fill: parent
                        margins: units.gu(2)
                    }
                    spacing: units.gu(1.5)

                    Icon {
                        width: units.gu(3.5)
                        height: units.gu(3.5)
                        anchors.verticalCenter: parent.verticalCenter
                        name: privacySettings.micEnabled ? "audio-input-microphone-symbolic" : "audio-input-microphone-muted-symbolic"
                        color: privacySettings.micEnabled ? "#4CD964" : "#FF5A5F"
                    }

                    Column {
                        width: parent.width - units.gu(12)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: units.gu(0.4)

                        Label {
                            text: "Microphone"
                            font.bold: true
                            textSize: Label.Medium
                        }
                        Label {
                            width: parent.width
                            elide: Text.ElideRight
                            textSize: Label.Small
                            color: privacySettings.micEnabled ? "#8CE99A" : "#FFA8A8"
                            text: privacySettings.micEnabled ? "Active (internal + 3.5 mm)" : "Blocked globally (muted)"
                        }
                    }

                    Switch {
                        anchors.verticalCenter: parent.verticalCenter
                        checked: privacySettings.micEnabled
                        onClicked: privacySettings.micEnabled = checked
                    }
                }
            }

            // Camera Card
            Rectangle {
                width: parent.width
                height: units.gu(11)
                radius: units.gu(1.2)
                color: privacySettings.cameraEnabled ? "#1B2E26" : "#381B1E"
                border.width: units.dp(1)
                border.color: privacySettings.cameraEnabled ? "#2E8B57" : "#D9534F"

                Row {
                    anchors {
                        fill: parent
                        margins: units.gu(2)
                    }
                    spacing: units.gu(1.5)

                    Icon {
                        width: units.gu(3.5)
                        height: units.gu(3.5)
                        anchors.verticalCenter: parent.verticalCenter
                        name: privacySettings.cameraEnabled ? "camera-app-symbolic" : "close"
                        color: privacySettings.cameraEnabled ? "#4CD964" : "#FF5A5F"
                    }

                    Column {
                        width: parent.width - units.gu(12)
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: units.gu(0.4)

                        Label {
                            text: "Camera"
                            font.bold: true
                            textSize: Label.Medium
                        }
                        Label {
                            width: parent.width
                            elide: Text.ElideRight
                            textSize: Label.Small
                            color: privacySettings.cameraEnabled ? "#8CE99A" : "#FFA8A8"
                            text: privacySettings.cameraEnabled ? "Active (front + rear)" : "Blocked globally (HAL stopped)"
                        }
                    }

                    Switch {
                        anchors.verticalCenter: parent.verticalCenter
                        checked: privacySettings.cameraEnabled
                        onClicked: privacySettings.cameraEnabled = checked
                    }
                }
            }
        }
    }
}
